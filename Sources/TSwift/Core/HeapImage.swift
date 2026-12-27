import Darwin
import Synchronization

/// The start of the heap as an earlier run of the program left it, with the texts that were interned.
///
/// It is mapped from a file to where it was, so that every handle in it is right. Pages come in when they are
/// read, and are only copied when they are written to.
struct HeapImage: @unchecked Sendable {
    let file: Int32
    /// Where in the file the second page of the heap is. The first is always empty.
    let offset: Int
    /// Where the image ends, in bytes from the start of the heap.
    let end: UInt
    /// The table of interned texts. Has to stay readable.
    let texts: UnsafeRawPointer

    private struct State {
        var image: HeapImage?
        /// Whether the heap exists already, so that it is too late for an image.
        var isSettled = false
    }

    private static let state = Mutex(State())

    /// Makes the heap start as `image`. Fails if the heap is in use.
    static func adopt(_ image: HeapImage) -> Bool {
        let isInTime = state.withLock { state in
            if state.isSettled { return false }
            (state.image, state.isSettled) = (image, true)
            return true
        }
        // Mapped right away, while the file is open.
        if isInTime { _ = InternTable.shared }
        return isInTime
    }

    /// What the heap is to start with. Asking settles it.
    static var adopted: HeapImage? {
        state.withLock { state in
            state.isSettled = true
            return state.image
        }
    }

    func map() {
        let start = UnsafeMutableRawPointer(bitPattern: Heap.base + Heap.pageBytes)
        let mapped = mmap(start, Int(end - Heap.pageBytes), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, file, off_t(offset))
        precondition(mapped == start, "TSwift could not map its saved heap")
    }
}
