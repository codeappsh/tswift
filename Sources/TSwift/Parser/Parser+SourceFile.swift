/// A place that loads another module while running, and the name it asks for.
struct DynamicImport {
    let node: Node
    let specifier: Node
}

extension SourceFile {
    static func parse(_ source: SourceText, options: ParseOptions, scriptKind: ScriptKind, cache: TextCache) -> SourceFile {
        var parser = Parser(source: source, options: options, scriptKind: scriptKind, cache: cache)
        return parser.parseFile()
    }
}

extension Parser {
    fileprivate mutating func parseFile() -> SourceFile {
        if scriptKind != .json, options.isDeclarationFile { contextFlags |= .ambient }
        nextToken()
        let pos = nodePos
        var root = scriptKind == .json ? parseJSON() : parseScript()
        if scriptKind == .json { validateJSON(root) }
        var moduleIndicator = findModuleIndicator(root)
        if scriptKind != .json, !options.isDeclarationFile, moduleIndicator.exists, !possibleAwaitSpans.isEmpty {
            root = parseTopLevelAwaitAgain(root, pos)
            if isJavaScript { commonJSModuleIndicator = findCommonJSIndicator(in: root) }
            moduleIndicator = findModuleIndicator(root)
        }
        return makeSourceFile(root, moduleIndicator)
    }

    private mutating func parseScript() -> Node {
        let pos = nodePos
        topLevelStart = scratch.count
        let start = parseElements(.sourceElements) { $0.parseTopLevelStatement() }
        let end = nodePos
        let jsDoc = jsDocMark
        let endOfFile = finish(factory.makeToken(.endOfFile), end)
        endOfFile.end = source.count
        attachJSDoc(to: endOfFile, jsDoc)
        for node in reparseList { scratch.push(node) }
        reparseList = []
        let statements = popList(start, pos: pos, end: end)
        return finish(factory.makeSourceFile(statements: statements, endOfFileToken: endOfFile), pos, source.count)
    }

    private mutating func parseTopLevelStatement() -> Node {
        statementHasAwaitIdentifier = false
        let statement = parseStatement()
        if _slowPath(statementHasAwaitIdentifier), !statement.flags.has(.awaitContext) { noteAwait() }
        return statement
    }

    /// `await` was used as a name. If the file turns out to be a module it was not one after all.
    private mutating func noteAwait() {
        // Declarations made from JSDoc go before the statement they came with.
        let index = scratch.count - topLevelStart + reparseList.count
        if possibleAwaitSpans.last == index {
            possibleAwaitSpans[possibleAwaitSpans.count - 1] = index + 1
        } else {
            possibleAwaitSpans += [index, index + 1]
        }
    }

    private mutating func makeSourceFile(_ root: Node, _ moduleIndicator: Node) -> SourceFile {
        let pragmas = Pragma.read(from: source)
        root.flags |= sourceFlags
        var commonJS = Node.none
        if moduleIndicator.isNone || moduleIndicator == root {
            if commonJSModuleIndicator.isNone, jsDocHasCommonJSConstruct {
                commonJSModuleIndicator = findCommonJSIndicator(in: root)
            }
            commonJS = commonJSModuleIndicator
        }
        let (nodes, texts) = (factory.arena.finish(), scanner.longText.finish())
        scanner.cache.spare.pointee.nodes = nodes.left
        scanner.cache.spare.pointee.texts = texts.left
        let file = SourceFile(options: options, source: source, scriptKind: scriptKind, node: root, chunks: nodes.used + texts.used)
        file.externalModuleIndicator = moduleIndicator
        file.commonJSModuleIndicator = commonJS
        file.pragmas = pragmas
        applyPragmas(to: file)
        file.directives = scanner.directives
        file.diagnostics = scanner.diagnostics.items
        file.jsDocDiagnostics = jsDocDiagnostics
        if isJavaScript { file.jsDiagnostics = jsDiagnostics }
        for diagnostics in [file.diagnostics, file.jsDocDiagnostics, file.jsDiagnostics] { file.own(diagnostics) }
        file.jsDocInfos = jsDocInfos
        file.reparsedClones = reparsedClones.sorted { ($0.pos, $0.end) < ($1.pos, $1.end) }
        file.nodeCount = factory.nodeCount
        file.identifierCount = identifierCount
        if scriptKind != .json { file.collectModuleReferences(dynamicImports) }
        return file
    }

    private mutating func applyPragmas(to file: SourceFile) {
        for pragma in file.pragmas {
            switch pragma.name {
            case .reference: applyReference(pragma, to: file)
            // The last one in the file wins.
            case .tsCheck, .tsNoCheck: file.checkJSDirective = CheckJSDirective(isEnabled: pragma.name == .tsCheck, range: pragma.comment)
            case .jsx, .jsxFrag, .jsxImportSource, .jsxRuntime: break
            }
        }
    }

    private mutating func applyReference(_ pragma: Pragma, to file: SourceFile) {
        let arguments = pragma.arguments
        let preserve = arguments["preserve"]?.value == "true"
        if arguments["no-default-lib"]?.value == "true" { return }
        if let types = arguments["types"] {
            let mode = arguments["resolution-mode"].map { parseResolutionMode($0) } ?? .none
            file.typeReferences.append(FileReference(fileName: types.value, range: types.range, resolutionMode: mode, preserve: preserve))
        } else if let lib = arguments["lib"] {
            file.libReferences.append(FileReference(fileName: lib.value, range: lib.range, preserve: preserve))
        } else if let path = arguments["path"] {
            file.referencedFiles.append(FileReference(fileName: path.value, range: path.range, preserve: preserve))
        } else {
            error(.invalid_reference_directive_syntax, at: pragma.comment)
        }
    }

    private mutating func parseResolutionMode(_ argument: Pragma.Argument) -> FileReference.ResolutionMode {
        switch argument.value {
        case "import": return .esm
        case "require": return .commonJS
        default:
            error(.x_resolution_mode_should_be_either_require_or_import, at: argument.range)
            return .none
        }
    }
}
