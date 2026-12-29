/// Files that no other file can get to, which are mostly tests. In VS Code, half of the memory of all trees is theirs.
///
/// Checkers get to a file through imports, through what it declares for everybody or adds to other modules, and by looking for a
/// module that exports something, to name that in an error. So these are modules that nobody imports, without exports.
enum LeafFiles {
    static func mark(_ program: Program) {
        // It takes the trees to look for errors in declaration files, which is done at the end.
        if program.options.getEmitDeclarations() { return }
        for file in program.files {
            for name in file.unfollowed { program.file(at: name.string)?.isUsed = true }
        }
        for file in program.files where !file.isUsed && isAlone(file.source) { file.source.isLeaf = true }
    }

    private static func isAlone(_ source: SourceFile) -> Bool {
        guard source.scriptKind == .ts || source.scriptKind == .tsx, !source.isDeclarationFile, source.isBound else { return false }
        return source.isExternalModule && source.commonJSModuleIndicator.isNone && source.moduleAugmentations.isEmpty
            && source.ambientModuleNames.isEmpty && source.patternModules.isEmpty && source.globalExports.isNone
            && source.node.symbol.exports.isEmpty
    }
}
