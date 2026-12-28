/// The errors of one file, as they are shown: with the binder's, and without what comments ask to leave out.
struct FileChecker {
    let program: Program
    let file: ProgramFile
    let checker: Checker

    private var source: SourceFile { file.source }
    private var options: CompilerOptions { program.options }

    var diagnostics: [Diagnostic] {
        if Self.isSkipped(file, options) { return [] }
        source.bindIfNeeded(checker.scanCache)
        var all = source.bindDiagnostics + checker.getDiagnostics(source.node.asSourceFile, checker.diagnostics)
        if isPlainJS {
            // The parser reports the other decorators that are in the wrong place.
            let isParameterDecorator = { (code: Int32) in code == 1206 && !options.experimentalDecorators.isTrue }
            return file.diagnostics + all.filter { PlainJavaScript.errorCodes.contains($0.code) || isParameterDecorator($0.code) }
        }
        all = file.diagnostics + all
        if source.scriptKind.isJavaScript { all += source.jsDocDiagnostics }
        if options.noEmit.isTrue { all.removeAll(where: \.isSkippedWithoutEmit) }
        return source.directives.isEmpty ? all : applyDirectives(to: all)
    }

    // MARK: Which files

    private var isPlainJS: Bool {
        source.scriptKind.isJavaScript && source.checkJSDirective == nil && options.checkJs == .unknown
    }

    /// Whether no errors of this file are wanted.
    static func isSkipped(_ file: ProgramFile, _ options: CompilerOptions) -> Bool {
        let source = file.source
        if options.noCheck.isTrue { return true }
        if options.skipLibCheck.isTrue, source.isDeclarationFile { return true }
        if options.skipDefaultLibCheck.isTrue, file.isLibrary { return true }
        if let directive = source.checkJSDirective, !directive.isEnabled { return true }
        switch source.scriptKind {
        case .ts, .tsx: return false
        case .js, .jsx: return source.checkJSDirective == nil && options.checkJs == .false
        default: return true
        }
    }

    // MARK: @ts-ignore and @ts-expect-error

    private func applyDirectives(to diagnostics: [Diagnostic]) -> [Diagnostic] {
        let lines = source.lineMap
        var directives: [Int: (directive: CommentDirective, isUsed: Bool)] = [:]
        for directive in source.directives { directives[lines.line(of: directive.range.pos)] = (directive, false) }

        var kept = diagnostics.filter { diagnostic in
            // They count for the next line that has code.
            var line = lines.line(of: diagnostic.range.pos) - 1
            while line >= 0 {
                if directives[line] != nil {
                    directives[line]?.isUsed = true
                    return false
                }
                guard isBlankOrComment(lines.starts[line]) else { return true }
                line -= 1
            }
            return true
        }
        for (_, entry) in directives.sorted(by: { $0.key < $1.key }) where !entry.isUsed && entry.directive.kind == .expectError {
            let unused = Diagnostic(.unused_ts_expect_error_directive, entry.directive.range)
            unused.file = source.node.asSourceFile
            kept.append(unused)
        }
        return kept
    }

    private func isBlankOrComment(_ start: Int) -> Bool {
        var pos = start
        let text = source.source
        while pos < text.count, text.byte(pos) == 0x20 || text.byte(pos) == 0x09 { pos += 1 }
        if pos == text.count { return true }
        let byte = text.byte(pos)
        return byte == 0x0A || byte == 0x0D || byte == UInt8(ascii: "/") && text.byte(pos + 1) == UInt8(ascii: "/")
    }
}
