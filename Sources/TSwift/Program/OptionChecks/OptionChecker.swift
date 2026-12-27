/// Checks the options against each other and against the files they are for.
struct OptionChecker {
    let options: CompilerOptions
    let outputs: OutputPaths
    private(set) var diagnostics: [Diagnostic] = []

    static func check(_ options: CompilerOptions, _ files: [ProgramFile], roots: [String], directory: String) -> [Diagnostic] {
        var checker = OptionChecker(options: options, outputs: OutputPaths(options, files, directory: directory))
        checker.checkRemovedOptions()
        checker.checkEmitOptions()
        checker.checkFileList(roots, directory: directory)
        checker.checkPaths()
        checker.checkOutputDirectories()
        checker.checkJSXOptions()
        checker.checkModuleOptions()
        checker.checkOutputFiles()
        return checker.diagnostics
    }

    // MARK: Reporting

    /// Reports a problem where the configuration file sets the first of the options that is there.
    @discardableResult
    mutating func report(
        _ message: Message, _ arguments: [String], at names: [String], onValue: Bool = false
    ) -> Diagnostic {
        let file = options.configuration
        let member = names.lazy.compactMap { file?.option($0) }.min { $0.nameNode.pos < $1.nameNode.pos }
        guard let file, let member else { return report(message, arguments) }
        return add(file.diagnostic(message, arguments, at: onValue ? member.value : member.nameNode))
    }

    /// Reports a problem with the options as a whole.
    @discardableResult
    mutating func report(_ message: Message, _ arguments: [String] = []) -> Diagnostic {
        guard let file = options.configuration, let member = file.member("compilerOptions") else {
            return add(Diagnostic(message, TextRange(0, 0), arguments))
        }
        return add(file.diagnostic(message, arguments, at: member.nameNode))
    }

    @discardableResult
    mutating func add(_ diagnostic: Diagnostic) -> Diagnostic {
        diagnostics.append(diagnostic)
        return diagnostic
    }

    /// Reports a problem with a file where the program first refers to it.
    mutating func report(_ message: Message, _ arguments: [String], about file: ProgramFile) {
        let diagnostic = Diagnostic(message, TextRange(0, 0), arguments)
        guard let importer = file.importer, let place = importer.place(of: file) else {
            diagnostics.append(diagnostic)
            return
        }
        diagnostic.range = place
        diagnostic.file = importer.source.node.asSourceFile
        importer.diagnostics.append(diagnostic)
    }

    /// Reports a problem between options, which the message names.
    mutating func conflict(_ message: Message, _ first: String, _ others: String...) {
        report(message, [first] + others, at: [first] + others.prefix(1))
    }
}
