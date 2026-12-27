/// The file a module name refers to, or what was found instead.
struct ResolvedModule: Sendable {
    /// Nothing if no file was found.
    var fileName = Text.none
    var fileExtension = Text.none
    var isExternalLibrary = false
    /// Whether the name itself has the extension of a TypeScript file.
    var usesTSExtension = false
    /// Types that are there, but that the package does not export.
    var alternateResult = Text.none
    var packageName = Text.none

    var isResolved: Bool { !fileName.isEmpty }
}

/// What the nearest `package.json` says about a file.
struct SourceFileMetaData: Sendable {
    var packageJsonType = Text.none
    var packageJsonDirectory = Text.none
    var impliedNodeFormat = ModuleKind.none
}
