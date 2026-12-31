import Darwin
import os

/// A project that stays loaded while its files are being edited.
///
/// Give it the text of a file each time it changes, and ask it what can be typed. It can be used from any thread, one
/// call at a time: others wait. Places in a file are counted in UTF-16 units, as text views do.
public final class ProjectSession: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock()
    private var project: EditedProject

    /// `path` is the project's folder or its configuration file, and `libraryDirectory` is where TypeScript's own
    /// `lib.*.d.ts` files are. `import TypeScriptLibrary` for a version without it. Loads all files of the project. Nothing if there is no configuration that can be read.
    public init?(path: String, libraryDirectory: String) {
        WorkerThreads.priority = QOS_CLASS_USER_INITIATED
        let configuration = path.hasSuffix(".json") ? path : Path.join(path, "tsconfig.json")
        guard let project = EditedProject(configuration, libraryDirectory: libraryDirectory) else { return nil }
        self.project = project
    }

    /// For files that no configuration covers. It has only those given with `setText` and what they import, and never looks for
    /// others. `folder` is where their `package.json` is, if they have one: the types of its `@types` packages are known.
    public init(looseFilesIn folder: String, libraryDirectory: String) {
        WorkerThreads.priority = QOS_CLASS_USER_INITIATED
        project = EditedProject(.forLooseFiles(in: folder), libraryDirectory: libraryDirectory)
    }

    /// Takes over the text of a file from an editor. Files that were not part of the project become so.
    public func setText(_ text: String, of path: String) {
        withProject { $0.setText(SourceText(text), of: path) }
    }

    /// Goes back to what is on disk, for a file that was closed.
    public func close(_ path: String) {
        withProject { $0.setText(nil, of: path) }
    }

    /// What can be typed at a place in a file. Nothing if there is nothing to suggest.
    public func completions(in path: String, at offset: Int) -> CompletionList? {
        withProject { project in
            guard let file = project.file(path) else { return nil }
            let offsets = TextOffsets(file.source.source)
            return project.completions(in: file, at: offsets.byte(at: offset))?.map(offsets.utf16)
        }
    }

    /// What else has to change in a file when somebody picks an item, such as an import to add. The places are those in the
    /// text that the session has, from before the item is put in. They come in order and do not overlap.
    public func edits(for item: CompletionItem, in path: String) -> [TextEdit] {
        guard let fix = item.fix else { return [] }
        return withProject { project in
            guard let file = project.file(path) else { return [] }
            let offsets = TextOffsets(file.source.source)
            return project.edits(for: fix, in: file).map {
                TextEdit(range: offsets.utf16($0.range.lowerBound)..<offsets.utf16($0.range.upperBound), text: $0.text)
            }
        }
    }

    /// What to put behind a name to call it, when the name ends at a place in a file: parentheses, with functions for the
    /// parameters that take one. It is a snippet, as in `CompletionItem.snippet`. Nothing if the name isn't a function, is called
    /// already, or is only passed along. To find out about an item, first give the session the text with the item in it.
    public func call(in path: String, at offset: Int) -> String? {
        withProject { project in
            guard let file = project.file(path) else { return nil }
            return project.call(in: file, at: TextOffsets(file.source.source).byte(at: offset))
        }
    }

    /// What is wrong in a file, in the order of its text. Nothing if the project does not have the file.
    public func problems(in path: String) -> [Problem]? {
        withProject { project in
            guard let file = project.file(path) else { return nil }
            var offsets = OffsetReader(file.source.source)
            return project.problems(in: file).map { problem in
                var problem = problem
                let start = offsets.utf16(problem.range.lowerBound)
                problem.range = start..<offsets.utf16(problem.range.upperBound)
                return problem
            }
        }
    }

    /// Where the name at a place in a file is defined. Nothing if there is no name, or if it isn't defined anywhere.
    public func definitions(in path: String, at offset: Int) -> DefinitionList? {
        withProject { project in
            guard let file = project.file(path) else { return nil }
            let offsets = TextOffsets(file.source.source)
            guard var list = project.definitions(in: file, at: offsets.byte(at: offset)) else { return nil }
            list.word = offsets.utf16(list.word.lowerBound)..<offsets.utf16(list.word.upperBound)
            for index in list.places.indices {
                guard let text = project.text(of: list.places[index].path) else { continue }
                let (offsets, range) = (TextOffsets(text), list.places[index].range)
                list.places[index].range = offsets.utf16(range.lowerBound)..<offsets.utf16(range.upperBound)
            }
            return list
        }
    }

    /// Waits until it is known what all files and packages export. Lists made before that lack some names.
    public func waitForImports() { withProject { $0.waitForImports() } }

    /// Checking can go deep, so it gets a thread with a large stack.
    private func withProject<Result>(_ body: @escaping (EditedProject) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        let project = project
        nonisolated(unsafe) var result: Result?
        WorkerThreads.run(1) { _ in result = body(project) }
        return result!
    }
}

extension CompletionList {
    /// The same list with its places in other units.
    fileprivate func map(_ place: (Int) -> Int) -> CompletionList {
        func range(_ range: Range<Int>) -> Range<Int> { place(range.lowerBound)..<place(range.upperBound) }
        var list = self
        list.word = range(word)
        for index in items.indices where items[index].replacement != nil {
            list.items[index].replacement = items[index].replacement.map(range)
        }
        return list
    }
}
