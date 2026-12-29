/// The file a module name refers to, or what was found instead.
struct ResolvedModule: Sendable {
    /// Nothing if no file was found.
    var fileName = Text.none
    var fileExtension = Text.none
    var isExternalLibrary = false
    /// Whether the name itself has the extension of a TypeScript file.
    var usesTSExtension = false
    private var box: DetailBox?

    var isResolved: Bool { !fileName.isEmpty }
}

extension ResolvedModule {
    /// What most modules have nothing of, as they are files of the project. Large projects have hundreds of thousands.
    private struct Details: Sendable {
        var alternateResult = Text.none
        var packageName = Text.none
        var package = PackageID()
        var linkName = Text.none
        var problems: [ResolutionProblem] = []

        var isEmpty: Bool {
            alternateResult.isEmpty && packageName.isEmpty && package == PackageID() && linkName.isEmpty && problems.isEmpty
        }
    }

    private final class DetailBox: Sendable {
        let details: Details
        init(_ details: Details) { self.details = details }
    }

    private var details: Details {
        get { box?.details ?? Details() }
        set { box = newValue.isEmpty ? nil : DetailBox(newValue) }
    }

    /// Types that are there, but that the package does not export.
    var alternateResult: Text {
        get { box?.details.alternateResult ?? .none }
        set { details.alternateResult = newValue }
    }
    var packageName: Text {
        get { box?.details.packageName ?? .none }
        set { details.packageName = newValue }
    }
    var package: PackageID {
        get { box?.details.package ?? PackageID() }
        set { details.package = newValue }
    }
    /// The path before following symbolic links, if there were any.
    var linkName: Text {
        get { box?.details.linkName ?? .none }
        set { details.linkName = newValue }
    }
    /// What went wrong while looking for it.
    var problems: [ResolutionProblem] {
        get { box?.details.problems ?? [] }
        set { details.problems = newValue }
    }
}

extension ResolvedModule {
    /// Why the file cannot be used with these options, if it cannot.
    func problem(_ options: CompilerOptions, isInDeclarationFile: Bool) -> Message? {
        let needsJSX: Message? = options.jsx == .none ? .module_0_was_resolved_to_1_but_jsx_is_not_set : nil
        let mayBeAny = options.noImplicitAny == .unknown ? !options.strict.isTrue : !options.noImplicitAny.isTrue
        let needsJS: Message? = options.getAllowJS() || mayBeAny ? nil : .could_not_find_a_declaration_file_for_module_0_1_implicitly_has_an_any_type
        switch fileExtension {
        case _ where !isResolved: return nil
        case FileExtension.tsx: return needsJSX
        case FileExtension.jsx: return needsJSX ?? needsJS
        case FileExtension.js, FileExtension.mjs, FileExtension.cjs: return needsJS
        case FileExtension.json:
            return options.getResolveJsonModule() ? nil : .module_0_was_resolved_to_1_but_resolveJsonModule_is_not_used
        case _ where FileExtension.isTypeScript(fileExtension): return nil
        default:
            let isAllowed = isInDeclarationFile || options.allowArbitraryExtensions.isTrue
            return isAllowed ? nil : .module_0_was_resolved_to_1_but_allowArbitraryExtensions_is_not_set
        }
    }
}

/// What the nearest `package.json` says about a file.
struct SourceFileMetaData: Sendable {
    var packageJsonType = Text.none
    var packageJsonDirectory = Text.none
    var impliedNodeFormat = ModuleKind.none
}
