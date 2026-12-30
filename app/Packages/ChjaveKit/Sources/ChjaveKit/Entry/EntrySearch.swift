import ChjaveCore

/// An entry of a list, and what a search found in its path.
public struct SearchHit: Equatable, Sendable {
    public let entry: Entry
    /// The characters found in `entry.path`, counted in Unicode scalars.
    private let positions: [UInt32]

    public init(entry: Entry, positions: [UInt32] = []) {
        self.entry = entry
        self.positions = positions
    }

    /// The characters found in the name: what a list highlights.
    public var namePositions: [UInt32] {
        let start = entry.folder.isEmpty ? 0 : UInt32(entry.folder.unicodeScalars.count) + 1
        return positions.compactMap { $0 >= start ? $0 - start : nil }
    }

    /// The same in the folder: why this entry and not its namesake.
    public var folderPositions: [UInt32] {
        let end = UInt32(entry.folder.unicodeScalars.count)
        return positions.filter { $0 < end }
    }
}

/// Searches a list as a person types. The core reads the list once, and again
/// only when it changed: a letter costs a small part of a millisecond, on the
/// main thread, so the results never lag behind the field.
@MainActor
public final class EntrySearch {
    private var entries: [Entry] = []
    private var index: EntryIndex?

    public init() {}

    /// The entries that match `query`, best first. Nothing typed keeps them
    /// all, in their order.
    public func hits(in entries: [Entry], for query: String) -> [SearchHit] {
        guard query.nonBlank != nil else { return entries.map { SearchHit(entry: $0) } }
        return index(of: entries).search(query: query).map {
            SearchHit(entry: entries[Int($0.index)], positions: $0.positions)
        }
    }

    private func index(of entries: [Entry]) -> EntryIndex {
        if let index, entries == self.entries { return index }
        let index = EntryIndex(paths: entries.map(\.path))
        self.entries = entries
        self.index = index
        return index
    }
}
