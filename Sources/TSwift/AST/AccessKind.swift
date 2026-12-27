/// How an expression uses the variable or property it names.
enum AccessKind {
    case read, write, readWrite

    /// `({ x: a } = { x: b })` turns what looks like a read into a write.
    var reversed: AccessKind {
        switch self {
        case .read: .write
        case .write: .read
        case .readWrite: .readWrite
        }
    }
}
