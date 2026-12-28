/// The options by the names they have on the command line and in `tsconfig.json`.
extension CompilerOptions {
    enum Option {
        case flag((CompilerOptions, Tristate) -> Void)
        case text((CompilerOptions, Text) -> Void)
        case list((CompilerOptions, Slice<Text>) -> Void)
        /// Of a file or folder. In a configuration file, it is relative to that file.
        case path((CompilerOptions, Text) -> Void)
        case paths((CompilerOptions, Slice<Text>) -> Void)
        /// The `paths` option.
        case mapping
        case number((CompilerOptions, Int) -> Void)
        /// One of a few words, in the order tsc lists them. Several may mean the same.
        case choice([(name: String, set: (CompilerOptions) -> Void)])
        /// Exists, but makes no difference here. With the kind of value it has.
        case unused(String)
    }

    /// The option for a name in any case.
    static func option(_ name: String) -> Option? { properName(name).flatMap { table[$0]?() } }

    /// How an option is really written.
    static func properName(_ name: String) -> String? { properNames[name.lowercased()] }
    static var allNames: [String] { Array(table.keys) }

    private static let properNames = Dictionary(uniqueKeysWithValues: table.keys.map { ($0.lowercased(), $0) })

    /// Sets an option from how it is written. False if it does not exist or cannot have this value.
    ///
    /// Paths are relative to `directory`.
    func set(_ name: String, to value: String, in directory: String) -> Bool {
        switch Self.option(name) {
        case .flag(let set):
            guard let flag = ["true": Tristate.true, "false": Tristate.false][value.lowercased()] else { return false }
            set(self, flag)
        case .text(let set): set(self, Text(value))
        case .path(let set): set(self, Text(Path.join(directory, value)))
        case .paths(let set):
            let items = value.split(separator: ",").map { Text(Path.join(directory, $0.trimmingPrefix(" ").description)) }
            set(self, memory.use { Slice(items) })
        case .list(let set):
            let items = value.split(separator: ",").map { Text($0.split(whereSeparator: \.isWhitespace).joined(separator: " ")) }
            set(self, memory.use { Slice(items) })
            if name.lowercased() == "lib" { hasLib = true }
        case .number(let set):
            guard let number = Int(value) else { return false }
            set(self, number)
        case .choice(let choices):
            guard let choice = choices.first(where: { $0.name == value.lowercased() }) else { return false }
            choice.set(self)
        case .mapping, .unused, nil: return false
        }
        return true
    }

    private static func choices<Value>(_ set: @escaping (CompilerOptions, Value) -> Void,
                                       _ values: KeyValuePairs<String, Value>) -> Option {
        .choice(values.map { name, value in (name, { set($0, value) }) })
    }

    /// Made when they are asked for. Making all of them takes longer than reading a configuration file.
    nonisolated(unsafe) private static let table: [String: () -> Option] = [
        "module": { choices({ $0.module = $1 }, [
            "commonjs": .commonJS, "amd": .amd, "system": .system, "umd": .umd, "es6": .es2015, "es2015": .es2015,
            "es2020": .es2020, "es2022": .es2022, "esnext": .esNext, "node16": .node16, "node18": .node18,
            "node20": .node20, "nodenext": .nodeNext, "preserve": .preserve,
        ]) },
        "target": { choices({ $0.target = $1 }, [
            "es5": .es5, "es6": .es2015, "es2015": .es2015, "es2016": .es2016, "es2017": .es2017, "es2018": .es2018,
            "es2019": .es2019, "es2020": .es2020, "es2021": .es2021, "es2022": .es2022, "es2023": .es2023,
            "es2024": .es2024, "es2025": .es2025, "es2026": .es2026, "esnext": .esnext,
        ]) },
        "jsx": { choices({ $0.jsx = $1 }, [
            "preserve": .preserve, "react-native": .reactNative, "react-jsx": .reactJSX, "react-jsxdev": .reactJSXDev,
            "react": .react,
        ]) },
        "moduleResolution": { choices({ $0.moduleResolution = $1 }, [
            "node16": .node16, "nodenext": .nodeNext, "bundler": .bundler, "classic": .classic, "node": .node10,
            "node10": .node10,
        ]) },
        "moduleDetection": { choices({ $0.moduleDetection = $1 }, ["auto": .auto, "legacy": .legacy, "force": .force]) },
        "maxNodeModuleJsDepth": { .number { $0.maxNodeModuleJsDepth = $1 } },
        "allowJs": { .flag { $0.allowJs = $1 } },
        "allowArbitraryExtensions": { .flag { $0.allowArbitraryExtensions = $1 } },
        "allowImportingTsExtensions": { .flag { $0.allowImportingTsExtensions = $1 } },
        "allowNonTsExtensions": { .flag { $0.allowNonTsExtensions = $1 } },
        "allowUmdGlobalAccess": { .flag { $0.allowUmdGlobalAccess = $1 } },
        "allowUnreachableCode": { .flag { $0.allowUnreachableCode = $1 } },
        "allowUnusedLabels": { .flag { $0.allowUnusedLabels = $1 } },
        "checkJs": { .flag { $0.checkJs = $1 } },
        "composite": { .flag { $0.composite = $1 } },
        "emitDecoratorMetadata": { .flag { $0.emitDecoratorMetadata = $1 } },
        "declaration": { .flag { $0.declaration = $1 } },
        "deduplicatePackages": { .flag { $0.deduplicatePackages = $1 } },
        "erasableSyntaxOnly": { .flag { $0.erasableSyntaxOnly = $1 } },
        "exactOptionalPropertyTypes": { .flag { $0.exactOptionalPropertyTypes = $1 } },
        "experimentalDecorators": { .flag { $0.experimentalDecorators = $1 } },
        "forceConsistentCasingInFileNames": { .flag { $0.forceConsistentCasingInFileNames = $1 } },
        "importHelpers": { .flag { $0.importHelpers = $1 } },
        "isolatedModules": { .flag { $0.isolatedModules = $1 } },
        "isolatedDeclarations": { .flag { $0.isolatedDeclarations = $1 } },
        "stripInternal": { .flag { $0.stripInternal = $1 } },
        "libReplacement": { .flag { $0.libReplacement = $1 } },
        "suppressOutputPathCheck": { .flag { $0.suppressOutputPathCheck = $1 } },
        "noEmit": { .flag { $0.noEmit = $1 } },
        "noCheck": { .flag { $0.noCheck = $1 } },
        "noErrorTruncation": { .flag { $0.noErrorTruncation = $1 } },
        "noFallthroughCasesInSwitch": { .flag { $0.noFallthroughCasesInSwitch = $1 } },
        "noImplicitAny": { .flag { $0.noImplicitAny = $1 } },
        "noImplicitThis": { .flag { $0.noImplicitThis = $1 } },
        "noImplicitReturns": { .flag { $0.noImplicitReturns = $1 } },
        "noLib": { .flag { $0.noLib = $1 } },
        "noPropertyAccessFromIndexSignature": { .flag { $0.noPropertyAccessFromIndexSignature = $1 } },
        "noUncheckedIndexedAccess": { .flag { $0.noUncheckedIndexedAccess = $1 } },
        "noEmitOnError": { .flag { $0.noEmitOnError = $1 } },
        "noUnusedLocals": { .flag { $0.noUnusedLocals = $1 } },
        "noUnusedParameters": { .flag { $0.noUnusedParameters = $1 } },
        "noResolve": { .flag { $0.noResolve = $1 } },
        "noImplicitOverride": { .flag { $0.noImplicitOverride = $1 } },
        "noUncheckedSideEffectImports": { .flag { $0.noUncheckedSideEffectImports = $1 } },
        "preserveConstEnums": { .flag { $0.preserveConstEnums = $1 } },
        "preserveSymlinks": { .flag { $0.preserveSymlinks = $1 } },
        "resolveJsonModule": { .flag { $0.resolveJsonModule = $1 } },
        "resolvePackageJsonExports": { .flag { $0.resolvePackageJsonExports = $1 } },
        "resolvePackageJsonImports": { .flag { $0.resolvePackageJsonImports = $1 } },
        "disableDynamicImportExtensionRewriting": { .flag { $0.disableDynamicImportExtensionRewriting = $1 } },
        "rewriteRelativeImportExtensions": { .flag { $0.rewriteRelativeImportExtensions = $1 } },
        "skipLibCheck": { .flag { $0.skipLibCheck = $1 } },
        "stableTypeOrdering": { .flag { $0.stableTypeOrdering = $1 } },
        "strict": { .flag { $0.strict = $1 } },
        "strictBindCallApply": { .flag { $0.strictBindCallApply = $1 } },
        "strictBuiltinIteratorReturn": { .flag { $0.strictBuiltinIteratorReturn = $1 } },
        "strictFunctionTypes": { .flag { $0.strictFunctionTypes = $1 } },
        "strictNullChecks": { .flag { $0.strictNullChecks = $1 } },
        "strictPropertyInitialization": { .flag { $0.strictPropertyInitialization = $1 } },
        "skipDefaultLibCheck": { .flag { $0.skipDefaultLibCheck = $1 } },
        "useDefineForClassFields": { .flag { $0.useDefineForClassFields = $1 } },
        "useUnknownInCatchVariables": { .flag { $0.useUnknownInCatchVariables = $1 } },
        "verbatimModuleSyntax": { .flag { $0.verbatimModuleSyntax = $1 } },
        "allowSyntheticDefaultImports": { .flag { $0.allowSyntheticDefaultImports = $1 } },
        "alwaysStrict": { .flag { $0.alwaysStrict = $1 } },
        "downlevelIteration": { .flag { $0.downlevelIteration = $1 } },
        "esModuleInterop": { .flag { $0.esModuleInterop = $1 } },
        "noDtsResolution": { .flag { $0.noDtsResolution = $1 } },
        "noEmitForJsFiles": { .flag { $0.noEmitForJsFiles = $1 } },
        "ignoreDeprecations": { .text { $0.ignoreDeprecations = $1 } },
        "jsxFactory": { .text { $0.jsxFactory = $1 } },
        "jsxFragmentFactory": { .text { $0.jsxFragmentFactory = $1 } },
        "jsxImportSource": { .text { $0.jsxImportSource = $1 } },
        "declarationDir": { .path { $0.declarationDir = $1 } },
        "outDir": { .path { $0.outDir = $1 } },
        "project": { .path { $0.project = $1 } },
        "reactNamespace": { .text { $0.reactNamespace = $1 } },
        "rootDir": { .path { $0.rootDir = $1 } },
        "baseUrl": { .path { $0.baseUrl = $1 } },
        "outFile": { .path { $0.outFile = $1 } },
        "configFilePath": { .path { $0.configFilePath = $1 } },
        "pathsBasePath": { .path { $0.pathsBasePath = $1 } },
        "generateCpuProfile": { .path { $0.generateCpuProfile = $1 } },
        "generateTrace": { .path { $0.generateTrace = $1 } },
        "customConditions": { .list { $0.customConditions = $1 } },
        "lib": { .list { $0.lib = $1 } },
        "moduleSuffixes": { .list { $0.moduleSuffixes = $1 } },
        "rootDirs": { .paths { $0.rootDirs = $1 } },
        "typeRoots": { .paths { $0.typeRoots = $1 } },
        "types": { .list { $0.types = $1 } },
        "declarationMap": { .flag { $0.declarationMap = $1 } },
        "emitDeclarationOnly": { .flag { $0.emitDeclarationOnly = $1 } },
        "incremental": { .flag { $0.incremental = $1 } },
        "inlineSourceMap": { .flag { $0.inlineSourceMap = $1 } },
        "inlineSources": { .flag { $0.inlineSources = $1 } },
        "sourceMap": { .flag { $0.sourceMap = $1 } },
        "mapRoot": { .text { $0.mapRoot = $1 } },
        "sourceRoot": { .text { $0.sourceRoot = $1 } },
        "tsBuildInfoFile": { .path { $0.tsBuildInfoFile = $1 } },
        "paths": { .mapping },
        "assumeChangesOnlyAffectDirectDependencies": { .unused("boolean") },
        "diagnostics": { .unused("boolean") },
        "disableReferencedProjectLoad": { .unused("boolean") },
        "disableSizeLimit": { .unused("boolean") },
        "disableSolutionSearching": { .unused("boolean") },
        "disableSourceOfProjectReferenceRedirect": { .unused("boolean") },
        "emitBOM": { .unused("boolean") },
        "explainFiles": { .unused("boolean") },
        "extendedDiagnostics": { .unused("boolean") },
        "listEmittedFiles": { .unused("boolean") },
        "listFiles": { .unused("boolean") },
        "noEmitHelpers": { .unused("boolean") },
        "preserveWatchOutput": { .unused("boolean") },
        "pretty": { .unused("boolean") },
        "removeComments": { .unused("boolean") },
        "traceResolution": { .unused("boolean") },
        "newLine": { .unused("enum") },
        "plugins": { .unused("list") },
    ]
}
