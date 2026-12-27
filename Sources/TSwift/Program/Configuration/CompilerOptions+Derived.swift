/// What options come down to once their defaults and effects on each other are worked out.
extension CompilerOptions {
    func getEmitScriptTarget() -> ScriptTarget { target != .none ? target : .latestStandard }

    func getEmitModuleKind() -> ModuleKind {
        if module != .none { return module }
        let target = getEmitScriptTarget()
        if target == .esnext { return .esNext }
        if target >= .es2022 { return .es2022 }
        if target >= .es2020 { return .es2020 }
        return target >= .es2015 ? .es2015 : .commonJS
    }

    func getModuleResolutionKind() -> ModuleResolutionKind {
        guard [.unknown, .classic, .node10].contains(moduleResolution) else { return moduleResolution }
        switch getEmitModuleKind() {
        case .node16, .node18, .node20: return .node16
        case .nodeNext: return .nodeNext
        default: return .bundler
        }
    }

    func getAllowImportingTsExtensions() -> Bool { allowImportingTsExtensions.isTrue || rewriteRelativeImportExtensions.isTrue }

    func allowImportingTsExtensionsFrom(_ fileName: Text) -> Bool { getAllowImportingTsExtensions() || fileName.isDeclarationFile }

    func getResolveJsonModule() -> Bool {
        if resolveJsonModule != .unknown { return resolveJsonModule.isTrue }
        let module = getEmitModuleKind()
        return module == .node20 || module == .nodeNext || getModuleResolutionKind() == .bundler
    }

    func getAllowJS() -> Bool { allowJs != .unknown ? allowJs.isTrue : checkJs.isTrue }
    func getIsolatedModules() -> Bool { isolatedModules.isTrue || verbatimModuleSyntax.isTrue }
    func shouldPreserveConstEnums() -> Bool { preserveConstEnums.isTrue || getIsolatedModules() }
    func getJSXTransformEnabled() -> Bool { jsx == .react || jsx == .reactJSX || jsx == .reactJSXDev }

    /// The value of an option that `strict` turns on.
    func getStrictOptionValue(_ value: Tristate) -> Bool { value != .unknown ? value.isTrue : strict != .false }

    /// Whether `types` asks for every package it can find.
    func usesWildcardTypes() -> Bool { types.contains(Text("*")) }

    func getEmitStandardClassFields() -> Bool { useDefineForClassFields != .false && getEmitScriptTarget() >= .es2022 }

    func getUseDefineForClassFields() -> Bool {
        useDefineForClassFields == .unknown ? getEmitScriptTarget() >= .es2022 : useDefineForClassFields.isTrue
    }

    func getEmitDeclarations() -> Bool { declaration.isTrue || composite.isTrue }
}

extension ModuleKind {
    var isNonNodeESM: Bool { self >= .es2015 && self <= .esNext }
    var supportsImportAttributes: Bool { self >= .node18 && self <= .nodeNext || self == .preserve || self == .esNext }
    var supportsDeferredImports: Bool { self == .esNext || self == .preserve }
    var supportsSourcePhaseImports: Bool { self == .esNext || self == .nodeNext || self == .preserve }

    /// The name as Microsoft's messages have it.
    var name: Text {
        switch self {
        case .commonJS: Text("CommonJS")
        case .amd: Text("AMD")
        case .umd: Text("UMD")
        case .system: Text("System")
        case .es2015: Text("ES2015")
        case .es2020: Text("ES2020")
        case .es2022: Text("ES2022")
        case .esNext: Text("ESNext")
        case .node16: Text("Node16")
        case .node18: Text("Node18")
        case .node20: Text("Node20")
        case .nodeNext: Text("NodeNext")
        case .preserve: Text("Preserve")
        default: Text("None")
        }
    }
}
