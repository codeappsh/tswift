import Testing
@testable import TSwift

/// Lists and maps in the heap, checked against Swift's own.
@Suite struct CollectionTests {
    private func inArena(_ body: () -> Void) {
        _ = InternTable.shared
        let arena = UnsafeMutablePointer<Arena>.allocate(capacity: 1)
        arena.initialize(to: Arena())
        CurrentArena.with(arena, body)
        ChunkPool.shared.give(arena.pointee.finish().used)
        arena.deinitialize(count: 1)
        arena.deallocate()
    }

    @Test func nothingAndEmptyDiffer() {
        inArena {
            #expect(Slice<Int>.none.isNone && Slice<Int>(slot: Slice<Int>.none.slot).isNone)
            let empty = Slice<Int>(slot: Slice<Int>.empty.slot)
            #expect(empty.exists && empty.isEmpty)
            #expect(Slice<Int>(capacity: 0).exists)
            #expect(Slice<Int>.of(1).dropFirst(1).exists)
        }
    }

    @Test func storedListKeepsItsCount() {
        inArena {
            var list = Slice<Int>(capacity: 8)
            list.append(1)
            list.append(2)
            let two = Slice<Int>(slot: list.slot)
            list.append(3)
            let three = Slice<Int>(slot: list.slot)
            #expect(Array(two) == [1, 2])
            #expect(Array(three) == [1, 2, 3])
            var grown = two
            grown.append(9)
            #expect(Array(list) == [1, 2, 3] && Array(grown) == [1, 2, 9])
            #expect(Array(Slice<Int>(slot: list.dropFirst(1).slot)) == [2, 3])
        }
    }

    @Test func growingSharesRoomLikeGo() {
        inArena {
            let base = Slice([1, 2, 3, 4])
            var first = base.prefix(2)
            first.append(7)
            #expect(Array(base) == [1, 2, 7, 4])
            var clipped = base.clipped(0, 2)
            clipped.append(8)
            #expect(Array(base) == [1, 2, 7, 4] && Array(clipped) == [1, 2, 8])
        }
    }

    @Test func transformsMatchSwift() {
        inArena {
            for count in [0, 1, 2, 23, 24, 25, 200] {
                let numbers = (0..<count).map { ($0 &* 7919) % 101 }
                let slice = Slice(numbers)
                #expect(Array(slice.mapped { $0 + 1 }) == numbers.map { $0 + 1 })
                #expect(Array(slice.filtered { $0 % 3 != 0 }) == numbers.filter { $0 % 3 != 0 })
                #expect(Array(slice.sameMapped { $0 == 5 ? 6 : $0 }) == numbers.map { $0 == 5 ? 6 : $0 })
                #expect(same(slice.filtered { _ in true }, slice))
                let reversed = slice.copied()
                reversed.reverse()
                #expect(Array(reversed) == numbers.reversed())
                let sorted = slice.copied()
                sorted.sort { $0 - $1 }
                #expect(Array(sorted) == numbers.sorted())
                for target in [-1, 0, 50, 101] {
                    let (index, found) = sorted.binarySearch(target) { $0 - $1 }
                    #expect(index == numbers.sorted().firstIndex { $0 >= target } ?? count)
                    #expect(found == numbers.contains(target))
                }
            }
            #expect(Array(Slice([1, 2, 3, 4, 5]).deleting(1, 3)) == [1, 4, 5])
            #expect(Array(Slice([1, 2, 3]).inserting(9, at: 1)) == [1, 9, 2, 3])
        }
    }

    @Test func mapMatchesDictionary() {
        inArena {
            var random = SystemRandomNumberGenerator()
            let map = Map<Int, Int>.make()
            var expected: [Int: Int] = [:]
            for step in 0..<20_000 {
                let key = Int.random(in: 0..<3000, using: &random)
                if step % 5 == 0 { map.remove(key); expected[key] = nil } else { map[key] = step; expected[key] = step }
            }
            #expect(map.count == expected.count)
            for key in 0..<3000 { #expect(map.lookup(key) == (expected[key] ?? 0, expected[key] != nil)) }
            #expect(Dictionary(uniqueKeysWithValues: map.map { ($0.0, $0.1) }) == expected)
            #expect(Map<Int, Int>.none[4] == 0)
        }
    }

    @Test func mapKeepsOrder() {
        inArena {
            let map = Map<Int, Int>.make()
            for key in stride(from: 100, to: 0, by: -1) { map[key] = key }
            map.remove(50)
            #expect(Array(map.keys) == Array(stride(from: 100, to: 0, by: -1)).filter { $0 != 50 })
        }
    }
}

@Test func mapsForgetWhatWasRemovedLast() {
    _ = InternTable.shared
    var arena = Arena()
    withUnsafeMutablePointer(to: &arena) { arena in
        CurrentArena.with(arena) {
            let map = Map<Text, Int>.make()
            let names = (0..<100).map { Text("name\($0)") }
            for (index, name) in names.enumerated() { map[name] = index }
            for name in names.suffix(40).reversed() { map.remove(name) }
            map.remove(names[10])
            #expect(map.count == 59)
            #expect(names.enumerated().allSatisfy { map.has($1) == ($0 < 60 && $0 != 10) })
            map[names[80]] = 7
            #expect(map[names[80]] == 7)
        }
    }
}
