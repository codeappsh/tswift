import Testing
@testable import TSwift

/// Takes files for several threads in turn until all are gone.
private func takeAll(_ shares: FileShares, threads: [Int]) -> [Int: [Int]] {
    var taken: [Int: [Int]] = [:]
    var isDone = false
    while !isDone {
        isDone = true
        for thread in threads {
            guard let file = shares.next(for: thread) else { continue }
            taken[thread, default: []].append(file)
            isDone = false
        }
    }
    return taken
}

@Test func everyFileIsTakenOnce() {
    for (count, threads) in [(0, 3), (1, 4), (2, 6), (100, 1), (101, 7)] {
        let shares = FileShares((0..<count).map { .init(index: $0, size: $0 * 37 % 11, isAtTop: $0 % 5 == 0) }, threads: threads)
        let taken = takeAll(shares, threads: Array(0..<threads))
        #expect(taken.values.joined().sorted() == Array(0..<count))
    }
}

@Test func neighborsGoToOneThread() {
    let taken = takeAll(FileShares((0..<8).map { .init(index: $0, size: 10) }, threads: 2), threads: [0, 1])
    #expect(taken == [0: [0, 1, 2, 3], 1: [4, 5, 6, 7]])
}

@Test func anIdleThreadTakesOverFromABusyOne() {
    // Nobody works for the second thread, so the first has to do all of it.
    let taken = takeAll(FileShares((0..<20).map { .init(index: $0, size: 5) }, threads: 2), threads: [0])
    #expect(taken[0]?.sorted() == Array(0..<20))
}

@Test func filesAtTheTopStayWithTheirThread() {
    let files = (0..<20).map { FileShares.File(index: $0, size: 5, isAtTop: $0 == 7 || $0 == 19) }
    // The second thread starts with its own, and leaves the other to the first even when it has nothing else to do.
    let taken = takeAll(FileShares(files, threads: 2), threads: [1])
    #expect(taken[1]?.first == 19)
    #expect(taken[1]?.sorted() == (0..<20).filter { $0 != 7 })
}

@Test func filesOfAPackageStayTogether() {
    let files = (0..<40).map { FileShares.File(index: $0, size: 5, package: [2: 1, 9: 1, 30: 1, 3: 2, 4: 2][$0]) }
    let shares = FileShares(files, threads: 4)
    #expect((0..<5).map { _ in shares.next(for: 0) } == [2, 9, 30, 3, 4])
    #expect(takeAll(shares, threads: [3, 2, 1, 0]).values.joined().sorted() == (0..<40).filter { files[$0].package == nil })
}

@Test func longestPackagesComeFirstAndOthersHelpWithTheRest() {
    var files = (0..<12).map { FileShares.File(index: $0, size: 100) }
    // They are all in the first share.
    files.insert(contentsOf: [.init(index: 12, size: 5, package: 1), .init(index: 13, size: 30, package: 2), .init(index: 14, size: 5, package: 3),
                              .init(index: 15, size: 5, package: 3)], at: 0)
    let shares = FileShares(files, threads: 2)
    #expect(shares.next(for: 0) == 13)
    // The other one does the rest, and takes over the packages in the end.
    let taken = takeAll(shares, threads: [1])[1] ?? []
    #expect(taken.suffix(3) == [14, 15, 12])
    #expect(taken.sorted() == (0..<12) + [12, 14, 15])
    #expect(shares.next(for: 0) == nil)
}

@Test func filesInACircleAreEquallyDeep() {
    // 0 imports 1, which is in a circle with 2 and 3. 3 imports 4, which imports nothing.
    let imports = [[1, 4], [2], [3], [1, 4], [], [0, 1]]
    var depths = ImportDepths(count: imports.count)
    var isSeen: Set<Int> = []
    func visit(_ file: Int) {
        guard isSeen.insert(file).inserted else { return }
        depths.start(file)
        for other in imports[file] {
            visit(other)
            depths.note(other, importedBy: file)
        }
        depths.finish(file)
    }
    for file in imports.indices { visit(file) }
    #expect(imports.indices.map { depths[$0] } == [2, 1, 1, 1, 0, 3])
}

@Test func pathsAreKeys() {
    var map: PathMap<Int> = [:]
    let paths = (0..<500).map { "/folder/\($0 % 7)/file\($0).ts" }
    for (index, path) in paths.enumerated() { map[path] = index }
    #expect(map.count == 500)
    #expect(paths.enumerated().allSatisfy { map[$1] == $0 })
    // The same text, held in another way.
    #expect(map[String(paths[42].reversed().reversed())] == 42)
    #expect(map["/folder"] == nil)
}

@Test func onlyFilesThatNobodyCanSeeAreLeaves() {
    let files = [
        "/top.ts": "import { a } from './used'\nlet x: string = a",
        "/used.ts": "export const a = 1",
        "/named.ts": "import './used'\ndeclare module './mentioned' { interface M {} }",
        "/mentioned.ts": "import './used'\nlet y = 1",
        "/exporting.ts": "export const b = 1",
        "/script.ts": "let global = 1",
        "/global.ts": "import './used'\ndeclare global { interface G {} }",
    ]
    var options = CompilerOptions()
    options.noLib = .true
    let loader = ProgramLoader(options: options, fileSystem: MemoryFileSystem(files), directory: "/", libraryDirectory: "/lib", threads: 1)
    let program = loader.load(files.keys.sorted())
    LeafFiles.mark(program)
    #expect(program.files.filter(\.source.isLeaf).map(\.path) == ["/top.ts"])
}

@Test func partsOfAFileFindTheSameErrors() {
    let declarations = (0..<40).map { number in
        """
        export interface Shape\(number) extends Missing\(number) { next: Shape\(number + 1); size: number }
        export declare const value\(number): Box<\(number % 3 == 0 ? "string" : "number")>;
        """
    }
    let files = ["/long.d.ts": "export interface Box<T extends number> { content: T }\n" + declarations.joined(separator: "\n")]
    var options = CompilerOptions()
    options.noLib = .true
    func lines(threads: Int) -> [String] {
        let loader = ProgramLoader(options: options, fileSystem: MemoryFileSystem(files), directory: "/", libraryDirectory: "/lib", threads: 1)
        let program = loader.load(["/long.d.ts"])
        var shares = [FileShares.File(index: 0, size: program.files[0].source.node.end)]
        #expect(SplitFile.split(&shares, of: program, threads: threads).count == (threads == 1 ? 0 : threads))
        // Every checker reports that the types all programs need are missing.
        return ProjectTool.lines(ProgramChecker.check(program, threads: threads, reporting: .everything)).filter { $0.contains("long.d.ts") }
    }
    let expected = lines(threads: 1)
    #expect(expected.count > 50)
    #expect(lines(threads: 6) == expected)
}

@Test func partsComeFirst() {
    let taken = takeAll(FileShares((0..<4).map { .init(index: $0, size: 1) }, parts: [4, 5, 6], threads: 2), threads: [0, 1])
    #expect(taken[0]?.prefix(2) == [4, 6])
    #expect(taken[1]?.first == 5)
    #expect(taken.values.joined().sorted() == Array(0..<7))
}

@Test func checkersUseWhatOthersFound() {
    let files = ["/a.ts": """
        interface Array<T> { [index: number]: T }
        class Box<T> { constructor(public content: T) {} }
        enum Color { red, green }
        type Pair<T> = { first: T, second: T }
        declare function pair<T>(value: T): Pair<T>
        const box = new Box("text"), tuple = [1, Color.red] as const, both = pair(box), object = { box }
        let color = Color.green, either = Math() ? box : "none"
        function Math() { return tuple }
        const itself = () => itself
        """]
    var options = CompilerOptions()
    options.noLib = .true
    let loader = ProgramLoader(options: options, fileSystem: MemoryFileSystem(files), directory: "/", libraryDirectory: "/lib", threads: 1)
    let program = loader.load(["/a.ts"])
    let statements = program.files[0].source.node.asSourceFile.statements.nodes
    let sharedTypes = SharedTypes()
    func types(_ sharedTypes: SharedTypes?) -> [String] {
        let checker = Checker(program)
        checker.sharedTypes = sharedTypes
        defer { checker.close() }
        return checker.run {
            statements.filter { $0.kind == .variableStatement }.flatMap { statement in
                statement.asVariableStatement.declarationList.asVariableDeclarationList.declarations.nodes.map { declaration in
                    checker.typeToString(checker.getTypeOfSymbol(declaration.symbol)).string
                }
            }
        }
    }
    let expected = types(nil)
    #expect(expected.first == "Box<string>")
    #expect(types(sharedTypes) == expected)
    let described = statements.filter { $0.kind == .variableStatement }.flatMap { statement in
        statement.asVariableStatement.declarationList.asVariableDeclarationList.declarations.nodes.map { declaration in
            sharedTypes.description(for: UInt64(declaration.raw) << 1)?.isEmpty == false
        }
    }
    // Not the object, which only has its members, and not what stands for itself.
    #expect(described == [true, true, true, false, true, true, false])
    #expect(types(sharedTypes) == expected)
}
