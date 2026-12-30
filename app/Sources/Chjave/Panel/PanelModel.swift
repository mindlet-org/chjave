import ChjaveCore
import ChjaveKit
import Observation

/// What the search panel holds while it is open: the query, the matching
/// entries, the selected line.
@MainActor
@Observable
final class PanelModel {
    /// What the person typed in the search field.
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            failure = nil
            search()
        }
    }

    /// The entries to search in, the favorites then the most used. Set from
    /// the vault. A sync may bring some while the person is about to press
    /// `↵`: the line stays on the same entry, wherever it went.
    var entries: [Entry] = [] {
        didSet {
            guard entries != oldValue else { return }
            let path = selectedEntry?.path
            search()
            select(hits.firstIndex { $0.entry.path == path } ?? 0)
        }
    }

    /// The entries that match `query`, best first. This is the list on screen.
    private(set) var hits: [SearchHit] = []
    /// The line of `hits` that is selected.
    private(set) var selection = 0

    /// An error to show in place of the list, until the next key press.
    var failure: Failure?
    /// A click on the star of a line.
    @ObservationIgnored var onToggleFavorite: (Entry) -> Void = { _ in }
    /// True while an entry is being decrypted.
    var isWorking = false
    @ObservationIgnored private let finder = EntrySearch()

    var selectedEntry: Entry? {
        hits.indices.contains(selection) ? hits[selection].entry : nil
    }

    /// Moves the selection up (-1) or down (+1), stopping at both ends.
    func moveSelection(by offset: Int) {
        select(selection + offset)
    }

    func select(_ index: Int) {
        selection = min(max(index, 0), max(hits.count - 1, 0))
    }

    /// Takes the list again and goes to the line of an entry: a pin moved it.
    func follow(_ path: String, in entries: [Entry]) {
        self.entries = entries
        select(hits.firstIndex { $0.entry.path == path } ?? selection)
    }

    /// Empties the field for the next time the panel opens.
    func reset() {
        query = ""
        failure = nil
        isWorking = false
        selection = 0
    }

    private func search() {
        // Nothing typed yet: the favorites, each at its place. Then the core
        // ranks: a favorite only wins against an entry that matches as well.
        hits = finder.hits(in: query.isEmpty ? entries.favoritesFirst : entries, for: query)
        selection = 0
    }
}
