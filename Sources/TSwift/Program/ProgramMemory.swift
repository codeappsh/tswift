import os

/// Memory for what belongs to a program but to none of its files.
final class ProgramMemory: @unchecked Sendable {
    private var lock = OSAllocatedUnfairLock()
    private var factory = NodeFactory(in: .none)
    private let arena = UnsafeMutablePointer<Arena>.allocate(capacity: 1)

    init() { arena.initialize(to: Arena()) }

    deinit {
        ChunkPool.shared.give(factory.arena.finish().used)
        ChunkPool.shared.give(arena.pointee.finish().used)
        arena.deinitialize(count: 1)
        arena.deallocate()
    }

    /// Lists and maps that `body` makes go into this memory.
    func use<Result>(_ body: () -> Result) -> Result { CurrentArena.with(arena, body) }

    /// An import that a file has without writing it. Returns the name of the module.
    func makeImport(of name: String, in file: SourceFile) -> Node {
        lock.lock()
        defer { lock.unlock() }
        let specifier = factory.makeStringLiteral(text: Text(name), tokenFlags: .none)
        let declaration = factory.makeImportDeclaration(.importDeclaration, modifiers: .none, importClause: .none,
                                                        moduleSpecifier: specifier, attributes: .none)
        specifier.parent = declaration
        declaration.parent = file.node
        return specifier
    }
}
