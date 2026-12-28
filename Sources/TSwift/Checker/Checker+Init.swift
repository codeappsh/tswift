extension Checker {
    /// A checker for all the files of a program, or for its share of them.
    convenience init(_ program: Program) {
        self.init()
        run { initialize(program) }
    }

    /// Goes on with a new version of a file, and keeps what is known of all others. The old version has to stay in memory. Only
    /// for modules that no other file has looked into, and that do not share declarations with others.
    func replace(_ old: ProgramFile, with new: ProgramFile, in program: Program) {
        run {
            self.program = program
            files = program.sourceFiles
            externalModuleContainers = nil
            fileIndexMap[new.source.node.asSourceFile] = fileIndexMap[old.source.node.asSourceFile]
        }
    }
}
