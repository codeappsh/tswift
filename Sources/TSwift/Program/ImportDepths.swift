/// How long the longest chain of imports below each file is, worked out while the imports are followed.
///
/// Files that import each other in a circle have the same depth: one more than the deepest file they import outside of it.
/// This is Tarjan's algorithm.
struct ImportDepths {
    private static let unknown = Int32(-1)
    /// When each file was first seen.
    private var places: [Int32]
    /// The earliest file on the way to it that each one leads back to.
    private var earliest: [Int32]
    /// Of files that are finished.
    private var depths: [Int32]
    /// One more than the deepest finished file that each one imports.
    private var least: [Int32]
    /// Files of circles that may not be finished.
    private var open: [Int] = []
    private var next: Int32 = 0

    init(count: Int) {
        places = Array(repeating: Self.unknown, count: count)
        (earliest, depths, least) = (places, places, Array(repeating: 0, count: count))
    }

    subscript(_ number: Int) -> Int { Int(depths[number]) }

    mutating func start(_ number: Int) {
        (places[number], earliest[number]) = (next, next)
        next += 1
        open.append(number)
    }

    /// Called after the imported file was followed. Those that were never started, as they are missing, have no depth.
    mutating func note(_ number: Int, importedBy importer: Int) {
        if depths[number] != Self.unknown {
            least[importer] = max(least[importer], depths[number] + 1)
        } else if places[number] != Self.unknown {
            earliest[importer] = min(earliest[importer], earliest[number])
        }
    }

    mutating func finish(_ number: Int) {
        if earliest[number] != places[number] { return }
        let circle = open[open.lastIndex(of: number)!...]
        let depth = circle.lazy.map { [least] in least[$0] }.max()!
        for member in circle { depths[member] = depth }
        open.removeSubrange(circle.startIndex...)
    }
}
