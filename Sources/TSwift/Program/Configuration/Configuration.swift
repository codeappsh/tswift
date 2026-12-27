/// A project as its `tsconfig.json` describes it.
struct Configuration {
    struct Reference {
        let path: String
        let isCircular: Bool
    }

    let file: ConfigurationFile
    let options: CompilerOptions
    /// The files to start from.
    let fileNames: [String]
    let references: [Reference]
    let diagnostics: [Diagnostic]
}
