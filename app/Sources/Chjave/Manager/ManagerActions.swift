import AppKit
import ChjaveCore
import ChjaveKit

/// What the person can do in the main window. Every button and every key
/// ends up in one of these.
extension ManagerModel {
    // MARK: Copying

    func copyPassword() {
        copy { secret, entry in
            // An entry may hold recovery codes and no password.
            guard !secret.password.isEmpty else { return false }
            self.services.clipboard.copySecret(
                secret.password, kind: .password, entryPath: entry.path,
                lifetime: self.services.settings.clipboardLifetime)
            return true
        }
    }

    /// Copies the two-factor code. It leaves the clipboard when it stops
    /// being valid.
    func copyCode() {
        copy { secret, entry in
            let code = try secret.oneTimeCode()
            self.services.clipboard.copySecret(
                code.code, kind: .otp, entryPath: entry.path, lifetime: TimeInterval(code.remaining))
            return true
        }
    }

    /// A username is not a secret: it is copied in clear and stays.
    func copyUsername() {
        copy { secret, entry in
            guard let username = secret.username?.nonBlank else { return false }
            self.services.clipboard.copyPlain(username, kind: .username, entryPath: entry.path)
            return true
        }
    }

    /// Copies `export NAME='value'`, ready for a terminal. It holds the
    /// secret: it leaves the clipboard like a password.
    func copyExport() {
        copy { secret, entry in
            guard let name = secret.env?.nonBlank else { return false }
            self.services.clipboard.copySecret(
                exportLine(name: name, value: secret.password), kind: .export, entryPath: entry.path,
                lifetime: self.services.settings.clipboardLifetime)
            return true
        }
    }

    /// Copies the line that names the entry in a project's `.env.chjave`.
    /// A name and a path: copied in clear, and it stays.
    func copyReference() {
        copy { secret, entry in
            guard let name = secret.env?.nonBlank else { return false }
            let line = Formats.reference(variable: name, path: entry.path)
            self.services.clipboard.copyPlain(line, kind: .reference, entryPath: entry.path)
            return true
        }
    }

    /// Copies a recovery code, the next one unless told which, and crosses it
    /// out: a site takes each one once. The copy comes first: the day it is
    /// needed, nothing may come in between.
    func useRecoveryCode(_ code: RecoveryCode? = nil) {
        // One at a time: a code copied is a code crossed out.
        guard let entry = detail.entry, let code = code ?? detail.secret?.nextRecovery, !detail.marking.isRunning
        else { return }
        services.clipboard.copySecret(
            code.code, kind: .recovery, entryPath: entry.path, lifetime: services.settings.clipboardLifetime)
        Task {
            await detail.mark(code, used: true)
            await vault.markUsed(entry.path)
        }
    }

    /// Crosses out a code used elsewhere, or puts back one that was not.
    func markRecoveryCode(_ code: RecoveryCode, used: Bool) {
        Task { await detail.mark(code, used: used) }
    }

    /// Opens the address of the entry in the browser.
    func openAddress() {
        if let address = detail.secret?.url?.nonBlank { open(address: address) }
    }

    func open(address: String) {
        // "github.com" is how people write it; a browser wants a scheme.
        let text = address.contains("://") ? address : "https://" + address
        // Never a file of this Mac: a shared entry was written by someone else.
        if let url = URL(string: text), !url.isFileURL { NSWorkspace.shared.open(url) }
    }

    func clearClipboard() {
        services.clipboard.clearIfOurs()
    }

    /// `write` says whether there was something to copy: an entry that had
    /// nothing was not used.
    private func copy(_ write: @escaping @MainActor (SecretData, Entry) throws -> Bool) {
        guard let entry = selectedEntry else { return }
        Task {
            do {
                // The detail usually holds it already; if not, decrypt now.
                let isShown = detail.entry?.path == entry.path
                let secret = if isShown, let shown = detail.secret { shown } else { try await read(entry.path) }
                if try write(secret, entry) { await vault.markUsed(entry.path) }
            } catch is Locked {
            } catch {
                detail.fail(Failure(error), for: entry)
            }
        }
    }

    // MARK: Editing

    func beginEdit(addingRecovery: Bool = false) {
        guard let entry = detail.entry, let secret = detail.secret, sheet == nil else { return }
        detail.mask()
        form = EntryFormModel(entry: entry, secret: secret, addsRecovery: addingRecovery)
    }

    func cancelEdit() {
        // Being saved: it is too late to change one's mind.
        guard form?.saving.isRunning != true else { return }
        form = nil
        // The list may have changed under the form.
        entriesChanged()
    }

    func save() {
        guard let form, form.canSave else { return }
        Task {
            let path = form.trimmedPath
            let isSaved = await form.saving.completes {
                try await vault.update(form.entry.path, from: form.opened, to: form.secret, movingTo: path)
            }
            guard isSaved else { return }
            health.markStale()
            if self.form === form {
                self.form = nil
                show(written: path)
            } else {
                // The person went elsewhere meanwhile, and stays there.
                entriesChanged()
                if detail.entry?.path == path { detail.reload() }
            }
        }
    }

    /// Shows an entry just written, in the same list when it belongs there, so
    /// that the next one is made from it too; else in the whole store.
    private func show(written path: String) {
        entriesChanged()
        let isListed = section != .sync && section != .health && entryRows.contains { $0.path == path }
        if !isListed { section = .all }
        if !entryRows.contains(where: { $0.path == path }) { filter = "" }
        if selection == path { detail.show(selectedEntry) } else { select(path) }
    }

    // MARK: Two-factor codes

    /// Reads the QR code on the clipboard into the entry being edited or
    /// created. Says so when the clipboard holds no picture.
    func pasteQr() {
        let image = TwoFactor.clipboardImage()
        if let form {
            Task { await form.readQr(image) }
        } else if case .new(let new) = sheet, new.kind == .account {
            new.focus = .otp
            Task { await new.readQr(image) }
        }
    }

    /// `⌘V` with a picture on the clipboard, in a form that has a
    /// two-factor field: nothing else there takes a picture. A copied text
    /// is left to the field that has the keyboard.
    func pasteQrKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown,
            event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
            event.charactersIgnoringModifiers?.lowercased() == "v"
        else { return false }
        let hasField: Bool =
            if form != nil {
                true
            } else if case .new(let new) = sheet {
                new.kind == .account
            } else {
                false
            }
        guard hasField, TwoFactor.clipboardImage() != nil else { return false }
        pasteQr()
        return true
    }

    // MARK: Creating

    /// Opens the sheet for a new entry: in the folder being looked at, a
    /// secret for developers from their section. Elsewhere the name starts
    /// empty, and the folders are offered as it is typed.
    /// `name` starts the name field: what was typed in the search panel.
    func newEntry(named name: String = "") {
        // An entry being edited or an export on screen is not dropped for it.
        guard screen == .main, sheet == nil, form == nil, importing == nil else { return }
        var folder = ""
        if case .folder(let current) = section { folder = current }
        let devFolders = Set(vault.entries.filter(\.isDevSecret).map(\.folder)).filter { !$0.isEmpty }
        let new = NewEntryModel(
            folders: vault.folders, folder: folder,
            devFolders: FolderTree.sorted(devFolders),
            recentFolder: lastCreatedFolder, canDescribe: services.assistant.isReady,
            kind: section == .dev ? .dev : .account)
        // A name with its own folder ("perso/figma") is taken as typed.
        if !name.isEmpty {
            new.path = name.contains("/") ? name : new.path + name
            new.focus = .path
        }
        sheet = .new(new)
    }

    /// Asks the assistant where the account described goes, and fills the
    /// sheet with its answer. Nothing is created: the person checks first.
    func suggest() {
        guard case .new(let new) = sheet, new.canSuggest, let description = new.description.nonBlank else { return }
        let assistant = services.assistant
        new.startSuggesting()
        Task {
            do {
                new.apply(try await assistant.suggest(description, entries: vault.entries.map(\.path)))
            } catch {
                new.failSuggesting(Failure(assistant: error, provider: assistant.provider.name))
            }
        }
    }

    func create() {
        guard case .new(let new) = sheet, new.canCreate else { return }
        Task {
            let path = new.trimmedPath
            guard await new.saving.completes({ try await vault.add(path, new.secret) }) else { return }
            lastCreatedFolder = new.folder
            closeSheet(after: new.saving)
            filter = ""
            show(written: path)
        }
    }

    /// Who would be able to read the entry being created. Only its folder
    /// decides, so any name in that folder gives the answer.
    func loadReaders(for new: NewEntryModel) async {
        new.readers = await vault.readers(of: new.folder.isEmpty ? "x" : new.folder + "/x")
    }

    // MARK: Deleting

    func askDelete() {
        guard let entry = selectedEntry, sheet == nil, form == nil else { return }
        sheet = .delete(DeleteEntryModel(entry: entry))
    }

    func confirmDelete() {
        guard case .delete(let delete) = sheet else { return }
        let path = delete.entry.path
        // The line below takes the place of the one that goes.
        let next = entryRows.map(\.path).neighbour(of: path)
        Task {
            guard await delete.work.completes({ try await vault.remove(path) }) else { return }
            closeSheet(after: delete.work)
            if selection == path { select(next) }
        }
    }

    // MARK: Closing a sheet

    /// What `ESC`, the cancel button and a click beside the sheet do.
    func closeSheet() {
        // A plan being asked for, or a move being made, decides itself.
        if case .tidy = sheet { return closeTidy() }
        // What is being written cannot be taken back: the sheet waits for it,
        // and says how it went.
        guard !isSheetWorking else { return }
        sheet = nil
    }

    var isSheetWorking: Bool { sheet?.work?.isRunning == true }

    /// Takes away the sheet whose work just ended. Not the one in its place:
    /// Chjave may have locked meanwhile, and been opened again.
    func closeSheet(after work: Work) {
        if sheet?.work === work { sheet = nil }
    }

    // MARK: History

    /// Whether the selected entry has a history to open: the store must be
    /// a Git repository.
    var canOpenHistory: Bool {
        selectedEntry != nil && history == nil && form == nil && sheet == nil
            && vault.syncStatus?.isRepository == true
    }

    /// Opens the versions of the selected entry.
    func openHistory() {
        guard canOpenHistory, let entry = selectedEntry else { return }
        let history = HistoryModel(
            entry: entry, current: detail.entry?.path == entry.path ? detail.secret : nil, services: services)
        detail.mask()
        self.history = history
        history.open()
    }

    func closeHistory() {
        history = nil
    }

    func askRestore() {
        guard let history, sheet == nil, !history.isCurrent, history.selectedSecret != nil,
            !history.differences.isEmpty
        else { return }
        history.prepareRestore()
        sheet = .restore(history)
    }

    func confirmRestore() {
        guard case .restore(let history) = sheet else { return }
        Task {
            guard await history.restore() else { return }
            closeSheet(after: history.restoring)
            health.markStale()
            if detail.entry?.path == history.entry.path { detail.reload() }
        }
    }

    /// Copies the password of the version looked at. It leaves the
    /// clipboard like any password.
    func copyVersionPassword() {
        guard let history, let secret = history.selectedSecret, !secret.password.isEmpty else { return }
        services.clipboard.copySecret(
            secret.password, kind: .password, entryPath: history.entry.path,
            lifetime: services.settings.clipboardLifetime)
    }

    /// The id of a commit is not a secret: copied in clear.
    func copyCommitId() {
        guard let history, let version = history.selected else { return }
        services.clipboard.copyPlain(
            String(version.commit.id.prefix(7)), kind: .commit, entryPath: history.entry.path)
    }

    // MARK: Health

    /// Does what a point of the health says.
    func act(on point: HealthModel.Point) {
        switch point.action {
        case .backupKey: openSettings(.keys)
        case .sync: synchronize()
        case .settleConflict: openConflict()
        case .show(let title, let paths): section = .found(Found(title: title, paths: paths))
        case .showDev: section = .dev
        case nil: break
        }
    }

    // MARK: Conflict

    /// Opens the choice between the two versions of what both sides
    /// changed.
    func openConflict() {
        // Whatever sheet is open, it holds something the person is doing.
        guard screen == .main, form == nil, sheet == nil, importing == nil else { return }
        let conflict = ConflictModel(services: services)
        sheet = .conflict(conflict)
        conflict.open { [weak self] in self?.closeSheet() }
    }

    func confirmSettle() {
        guard case .conflict(let conflict) = sheet else { return }
        Task {
            guard await conflict.save() else { return }
            closeSheet(after: conflict.saving)
            health.markStale()
            detail.reload()
            await journal.refresh()
        }
    }

    // MARK: Sync and lock

    func synchronize() {
        // Stopped on a conflict: syncing again would stop the same way.
        if vault.syncBadge == .conflict {
            openConflict()
            return
        }
        Task {
            await vault.synchronize()
            await journal.refresh()
        }
    }

    func lock() {
        services.lock.lock()
    }

    /// Shows the entry a line of the journal talks about, if it still exists.
    func openJournalSelection() {
        if let path = journal.deleted { return undelete(path) }
        if let file = journal.deletedFile { return undeleteFile(file.name, of: file.path) }
        guard let change = journal.selectedLine?.change, ![.imported, .shared, .unshared].contains(change.kind),
            vault.entry(at: change.path) != nil
        else { return }
        section = .all
        select(change.path)
    }

    /// Puts back what the selected line says was deleted, and shows it.
    private func undelete(_ path: String) {
        Task {
            guard let back = await journal.undelete(path), let first = back.first else { return }
            if first == path {
                section = .all
                select(path)
            } else {
                section = .folder(path)
            }
        }
    }
}
