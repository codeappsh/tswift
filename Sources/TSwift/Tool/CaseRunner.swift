import Darwin

/// Runs Microsoft's test cases as their own tests do.
package final class CaseRunner {
    private let libraryDirectory: String
    /// The files that `@libFiles` names.
    private let testLibraries: [String: String]
    private let cache = LibraryCache()
    private let disk = DiskFileSystem()

    /// `reference` is the folder with Microsoft's repository.
    package init(reference: String) {
        libraryDirectory = "\(reference)/tsc/internal/bundled/libs"
        testLibraries = Self.files(in: "\(reference)/tsc/testdata/tests/lib")
    }

    private static func files(in folder: String) -> [String: String] {
        var files: [String: String] = [:]
        let disk = DiskFileSystem()
        func visit(_ path: String) {
            guard let directory = opendir(folder + path) else { return }
            defer { closedir(directory) }
            while let entry = readdir(directory) {
                let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: 1024) { String(cString: $0) } }
                if name.hasPrefix(".") { continue }
                if let text = disk.read("\(folder)\(path)/\(name)") { files["/.lib\(path)/\(name)"] = text.string(0, text.count) } else { visit("\(path)/\(name)") }
            }
        }
        visit("")
        return files
    }

    /// Prints the errors of every variant of a case, after a line with its name.
    package func run(_ path: String) {
        guard let source = SourceText(path: path) else { return print("@@ \(path) cannot be read") }
        let test = TestCase(path, source.string(0, source.count))
        for variant in test.variants {
            let stem = test.name.hasSuffix("x") ? test.name.dropLast(4) : test.name.dropLast(3)
            print("@@ \(variant.name.isEmpty ? String(stem) : "\(stem)(\(variant.name))")")
            fflush(stdout)
            if test.hasConfig { print("skipped: has a tsconfig.json") } else { check(test, variant) }
        }
        print("@@ done")
        fflush(stdout)
    }

    private func check(_ test: TestCase, _ variant: TestCase.Variant) {
        let options = options(variant)
        if let reason = Self.unsupported(options) { return print("skipped: \(reason)") }
        let directory = test.directory
        var files: [String: String] = [:]
        for unit in test.units { files[Path.join(directory, unit.name)] = unit.text }
        var roots = test.rootUnits.map { Path.join(directory, $0.name) }.filter { !$0.hasSuffix(".json") && !$0.hasSuffix(".tsbuildinfo") }
        let libraries = (variant.settings["libfiles"] ?? "").split(separator: ",").map { "/.lib/" + $0.filter { !$0.isWhitespace } }
        roots += libraries.filter { $0 != "/.lib/lib.d.ts" || options.noLib.isTrue }
        if !libraries.isEmpty || test.units.contains(where: { $0.text.contains("/.lib/") }) { files.merge(testLibraries) { own, _ in own } }

        var links: [String: String] = [:]
        for (link, target) in test.links { links[Path.join(directory, link)] = Path.join(directory, target) }
        let fileSystem = MemoryFileSystem(files, links: links, fallback: LibraryOnly(disk, libraryDirectory))
        let loader = ProgramLoader(options: options, fileSystem: fileSystem, directory: directory,
                                   libraryDirectory: libraryDirectory, threads: 1, libraryCache: cache)
        report(loader.load(roots), directory)
    }

    private func report(_ program: Program, _ directory: String) {
        var lines: Set<String> = []
        for file in program.files {
            for diagnostic in file.source.diagnostics + file.source.jsDiagnostics { lines.insert(line(diagnostic, file.source, directory)) }
        }
        for diagnostic in program.diagnostics + ProgramChecker.check(program) where diagnostic.category == .error {
            lines.insert(line(diagnostic, diagnostic.file.exists ? diagnostic.file.file : nil, directory))
        }
        for line in lines.sorted() { print(line) }
    }

    private func line(_ diagnostic: Diagnostic, _ file: SourceFile?, _ directory: String) -> String {
        let message = "error TS\(diagnostic.code): \(diagnostic.text.split(separator: "\n").first ?? "")"
        guard let file else { return message }
        let path = file.options.fileName
        if path.hasPrefix(libraryDirectory) { return "\(Path.fileName(of: path))(--,--): \(message)" }
        let (line, column) = file.lineMap.position(diagnostic.range.pos, in: file.source)
        let name = path.hasPrefix("/.src/") ? String(path.dropFirst(6)) : path
        return "\(name)(\(line + 1),\(column + 1)): \(message)"
    }

    private func options(_ variant: TestCase.Variant) -> CompilerOptions {
        let options = CompilerOptions()
        options.skipDefaultLibCheck = .true
        options.noErrorTruncation = .true
        for (name, value) in variant.settings { _ = options.set(name, to: value) }
        return options
    }

    /// What Microsoft's tests skip too.
    private static func unsupported(_ options: CompilerOptions) -> String? {
        if [.amd, .umd, .system].contains(options.module) { return "module" }
        if options.moduleResolution == .node10 || options.moduleResolution == .classic { return "moduleResolution" }
        if options.esModuleInterop == .false || options.allowSyntheticDefaultImports == .false { return "interop" }
        if !options.baseUrl.isEmpty || !options.outFile.isEmpty { return "baseUrl or outFile" }
        if options.target == .es5 { return "target" }
        return options.alwaysStrict == .false ? "alwaysStrict" : nil
    }
}

/// A file system that only shows the standard library, so that cases cannot see what else is on this disk.
private final class LibraryOnly: FileSystem {
    private let disk: DiskFileSystem
    private let folder: String

    init(_ disk: DiskFileSystem, _ folder: String) { (self.disk, self.folder) = (disk, folder) }

    func fileExists(_ path: String) -> Bool { path.hasPrefix(folder) && disk.fileExists(path) }
    func directoryExists(_ path: String) -> Bool { path.hasPrefix(folder) && disk.directoryExists(path) }
    func read(_ path: String) -> SourceText? { path.hasPrefix(folder) ? disk.read(path) : nil }
    func directories(in path: String) -> [String] { [] }
    func realPath(_ path: String) -> String { path }
}
