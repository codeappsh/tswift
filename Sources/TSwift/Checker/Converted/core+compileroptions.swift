extension NoCopy {
    // Lock is a no-op used by -copylocks checker from `go vet`.
    func lock() {
    }

    func unlock() {
    }
}

extension CompilerOptions {
    func getEmitScriptTarget() -> ScriptTarget {
        if target != .none {
            return target
        }
        return .latestStandard
    }

    func getEmitModuleKind() -> ModuleKind {
        if module != .none {
            return module
        }
        let target = getEmitScriptTarget()
        if target == .esNext {
            return .esNext
        }
        if target >= .es2022 {
            return .es2022
        }
        if target >= .es2020 {
            return .es2020
        }
        if target >= .es2015 {
            return .es2015
        }
        return .commonJS
    }

    func getModuleResolutionKind() -> ModuleResolutionKind {
        switch moduleResolution {
        case .unknown, .classic, .node10:
            switch getEmitModuleKind() {
            case .node16, .node18, .node20:
                return .node16
            case .nodeNext:
                return .nodeNext
            default:
                return .bundler
            }
        default:
            return moduleResolution
        }
    }

    func getEmitModuleDetectionKind() -> Int {
        if moduleDetection != .none {
            return moduleDetection
        }
        let moduleKind = getEmitModuleKind()
        if ModuleKind.node16 <= moduleKind && moduleKind <= .nodeNext {
            return .force
        }
        return .auto
    }

    func getResolvePackageJsonExports() -> Bool {
        return resolvePackageJsonExports.isTrueOrUnknown
    }

    func getResolvePackageJsonImports() -> Bool {
        return resolvePackageJsonImports.isTrueOrUnknown
    }

    func getAllowImportingTsExtensions() -> Bool {
        return allowImportingTsExtensions.isTrue || rewriteRelativeImportExtensions.isTrue
    }

    func allowImportingTsExtensionsFrom(_ fileName: Text) -> Bool {
        return getAllowImportingTsExtensions() || fileName.isDeclarationFile
    }

    func getResolveJsonModule() -> Bool {
        if resolveJsonModule != .unknown {
            return resolveJsonModule == .true
        }
        switch getEmitModuleKind() {
        // TODO in 6.0: add Node16/Node18
        case .node20, .nodeNext:
            return true
        default:
            break
        }
        return getModuleResolutionKind() == .bundler
    }

    func shouldPreserveConstEnums() -> Bool {
        return preserveConstEnums == .true || getIsolatedModules()
    }

    func getAllowJS() -> Bool {
        if allowJs != .unknown {
            return allowJs == .true
        }
        return checkJs == .true
    }

    func getJSXTransformEnabled() -> Bool {
        let jsx = jsx
        return jsx == .react || jsx == .reactJSX || jsx == .reactJSXDev
    }

    func getStrictOptionValue(_ value: Tristate) -> Bool {
        if value != .unknown {
            return value == .true
        }
        return strict != .false
    }

    func getEffectiveTypeRoots(_ currentDirectory: Text) -> (Slice<Text>, Bool) {
        var result: Slice<Text> = .none
        var fromConfig: Bool = false
        if typeRoots.exists {
            return (typeRoots, true)
        }
        var baseDir: Text = .none
        if !configFilePath.isEmpty {
            baseDir = configFilePath.directory
        } else {
            baseDir = currentDirectory
            if baseDir.isEmpty {
                // This was accounted for in the TS codebase, but only for third-party API usage
                // where the module resolution host does not provide a getCurrentDirectory().
                fatalError("cannot get effective type roots without a config file path or current directory")
            }
        }
        var typeRoots = Slice<Text>(capacity: strings_Count(baseDir.asString, Text("/")))
        baseDir.forEachAncestorDirectory({ (dir: Text) -> (LiteralValue, Bool) in
            typeRoots.append(dir.resolveDirectory(Text("node_modules/@types")))
            return (.none, false)
        })
        return (typeRoots, false)
    }

    // UsesWildcardTypes returns true if this option's types array includes "*"
    func usesWildcardTypes() -> Bool {
        return types.contains(Text("*"))
    }

    func getIsolatedModules() -> Bool {
        return isolatedModules == .true || verbatimModuleSyntax == .true
    }

    func isIncremental() -> Bool {
        return incremental.isTrue || composite.isTrue
    }

    func getEmitStandardClassFields() -> Bool {
        return useDefineForClassFields != .false && getEmitScriptTarget() >= .es2022
    }

    func getUseDefineForClassFields() -> Bool {
        if useDefineForClassFields == .unknown {
            return getEmitScriptTarget() >= .es2022
        }
        return useDefineForClassFields == .true
    }

    func getEmitDeclarations() -> Bool {
        return declaration.isTrue || composite.isTrue
    }

    func getAreDeclarationMapsEnabled() -> Bool {
        return declarationMap == .true && getEmitDeclarations()
    }

    func hasJsonModuleEmitEnabled() -> Bool {
        switch getEmitModuleKind() {
        case .system, .umd:
            return false
        default:
            break
        }
        return true
    }

    func getEffectiveRootDirs() -> Slice<Text> {
        return rootDirs
    }

    func getPathsBasePath(_ currentDirectory: Text) -> Text {
        if paths.count == 0 {
            return Text.none
        }
        if !pathsBasePath.isEmpty {
            return pathsBasePath
        }
        return currentDirectory
    }
}

extension ModuleKind {
    var isNonNodeESM: Bool {
        return self >= ModuleKind.es2015 && self <= ModuleKind.esNext
    }

    var supportsImportAttributes: Bool {
        return ModuleKind.node18 <= self && self <= ModuleKind.nodeNext || self == ModuleKind.preserve || self == ModuleKind.esNext
    }

    var supportsDeferredImports: Bool {
        return self == ModuleKind.esNext || self == ModuleKind.preserve
    }

    var supportsSourcePhaseImports: Bool {
        return self == ModuleKind.esNext || self == ModuleKind.nodeNext || self == ModuleKind.preserve
    }
}

func getNewLineKind(_ s: Text) -> Int {
    switch s {
    case "\r\n":
        return .crlf
    case "\n":
        return .lf
    default:
        return .none
    }
}

extension Int {
    var getNewLineCharacter: Text {
        switch self {
        case Int.crlf:
            return Text("\r\n")
        default:
            return Text("\n")
        }
    }
}
