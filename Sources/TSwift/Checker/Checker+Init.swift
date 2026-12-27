extension Checker {
    /// A checker for all the files of a program, or for its share of them.
    convenience init(_ program: Program) {
        self.init()
        run { initialize(program) }
    }
}
