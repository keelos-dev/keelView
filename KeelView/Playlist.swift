import Foundation
import Observation

/// The slideshow's order, made ahead of time so that swiping back shows what was just shown.
/// `items` is one or more rounds of the whole library; a new round is added before the last one ends.
@MainActor @Observable
final class Playlist {
    private(set) var items: [Photo] = []
    var index = 0

    @ObservationIgnored private var library: [Photo] = []
    @ObservationIgnored private var shuffle = true

    /// How many photos the order is made from.
    var count: Int { library.count }

    var current: Photo? { items.indices.contains(index) ? items[index] : nil }

    /// A new library or a new order. What was already shown stays where it is; what comes after is made again.
    func update(library new: [Photo], shuffle: Bool) {
        let sameOrder = shuffle == self.shuffle
        self.shuffle = shuffle
        library = new
        guard !new.isEmpty else {
            items = []
            index = 0
            return
        }
        let present = Set(new)
        let now = current
        if shuffle {
            // Keep the history (without photos that are gone), then everything else in a new order.
            let shown = sameOrder ? items.prefix(index + 1).filter { present.contains($0) } : (now.map { [$0] } ?? []).filter { present.contains($0) }
            let seen = Set(shown)
            var rest = new.filter { !seen.contains($0) }
            rest.shuffle()
            items = shown + rest
            index = max(0, shown.count - 1)
        } else {
            items = new
            index = now.flatMap { new.firstIndex(of: $0) } ?? 0
        }
        extend()
    }

    /// Makes sure something follows the current photo.
    func extend() {
        guard !library.isEmpty else { return }
        if index >= items.count - 2 {
            var round = library
            if shuffle {
                round.shuffle()
                // Not the same photo twice in a row across the seam.
                if round.count > 1, round.first == items.last { round.swapAt(0, round.count - 1) }
            }
            items.append(contentsOf: round)
        }
        // Old rounds go once they are far behind.
        let n = library.count
        if items.count > 3 * n, index > n + 50 {
            items.removeFirst(n)
            index -= n
        }
    }

    /// A photo that could not be loaded leaves the list.
    func drop(at i: Int) {
        guard items.indices.contains(i), i != index else { return }
        items.remove(at: i)
        if i < index { index -= 1 }
        extend()
    }
}
