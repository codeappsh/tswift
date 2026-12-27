/// The options by the names they have on the command line and in `tsconfig.json`.
extension CompilerOptions {
    enum Option {
        case flag(ReferenceWritableKeyPath<CompilerOptions, Tristate>)
        case text(ReferenceWritableKeyPath<CompilerOptions, Text>)
        case list(ReferenceWritableKeyPath<CompilerOptions, Slice<Text>>)
        /// Of a file or folder. In a configuration file, it is relative to that file.
        case path(ReferenceWritableKeyPath<CompilerOptions, Text>)
        case paths(ReferenceWritableKeyPath<CompilerOptions, Slice<Text>>)
        /// The `paths` option.
        case mapping
        case number(ReferenceWritableKeyPath<CompilerOptions, Int>)
        /// One of a few words, in the order tsc lists them. Several may mean the same.
        case choice([(name: String, set: (CompilerOptions) -> Void)])
        /// Exists, but makes no difference here. With the kind of value it has.
        case unused(String)
    }

    /// The option for a name in any case.
    static func option(_ name: String) -> Option? { properName(name).flatMap { table[$0] } }

    /// How an option is really written.
    static func properName(_ name: String) -> String? { properNames[name.lowercased()] }
    static var allNames: [String] { Array(table.keys) }

    private static let properNames = Dictionary(uniqueKeysWithValues: table.keys.map { ($0.lowercased(), $0) })

    /// Sets an option from how it is written. False if it does not exist or cannot have this value.
    ///
    /// Paths are relative to `directory`.
    func set(_ name: String, to value: String, in directory: String) -> Bool {
        switch Self.option(name) {
        case .flag(let path):
            guard let flag = ["true": Tristate.true, "false": Tristate.false][value.lowercased()] else { return false }
            self[keyPath: path] = flag
        case .text(let path): self[keyPath: path] = Text(value)
        case .path(let path): self[keyPath: path] = Text(Path.join(directory, value))
        case .paths(let path):
            let items = value.split(separator: ",").map { Text(Path.join(directory, $0.trimmingPrefix(" ").description)) }
            self[keyPath: path] = memory.use { Slice(items) }
        case .list(let path):
            let items = value.split(separator: ",").map { Text($0.split(whereSeparator: \.isWhitespace).joined(separator: " ")) }
            self[keyPath: path] = memory.use { Slice(items) }
            if name.lowercased() == "lib" { hasLib = true }
        case .number(let path):
            guard let number = Int(value) else { return false }
            self[keyPath: path] = number
        case .choice(let choices):
            guard let choice = choices.first(where: { $0.name == value.lowercased() }) else { return false }
            choice.set(self)
        case .mapping, .unused, nil: return false
        }
        return true
    }

    private static func choices<Value>(_ path: ReferenceWritableKeyPath<CompilerOptions, Value>,
                                       _ values: KeyValuePairs<String, Value>) -> Option {
        .choice(values.map { name, value in (name, { $0[keyPath: path] = value }) })
    }

    nonisolated(unsafe) private static let table: [String: Option] = [
        "module": choices(\.module, [
            "commonjs": .commonJS, "amd": .amd, "system": .system, "umd": .umd, "es6": .es2015, "es2015": .es2015,
            "es2020": .es2020, "es2022": .es2022, "esnext": .esNext, "node16": .node16, "node18": .node18,
            "node20": .node20, "nodenext": .nodeNext, "preserve": .preserve,
        ]),
        "target": choices(\.target, [
            "es5": .es5, "es6": .es2015, "es2015": .es2015, "es2016": .es2016, "es2017": .es2017, "es2018": .es2018,
            "es2019": .es2019, "es2020": .es2020, "es2021": .es2021, "es2022": .es2022, "es2023": .es2023,
            "es2024": .es2024, "es2025": .es2025, "es2026": .es2026, "esnext": .esnext,
        ]),
        "jsx": choices(\.jsx, [
            "preserve": .preserve, "react-native": .reactNative, "react-jsx": .reactJSX, "react-jsxdev": .reactJSXDev,
            "react": .react,
        ]),
        "moduleResolution": choices(\.moduleResolution, [
            "node16": .node16, "nodenext": .nodeNext, "bundler": .bundler, "classic": .classic, "node": .node10,
            "node10": .node10,
        ]),
        "moduleDetection": choices(\.moduleDetection, ["auto": .auto, "legacy": .legacy, "force": .force]),
        "maxNodeModuleJsDepth": .number(\.maxNodeModuleJsDepth),
        "allowJs": .flag(\.allowJs),
        "allowArbitraryExtensions": .flag(\.allowArbitraryExtensions),
        "allowImportingTsExtensions": .flag(\.allowImportingTsExtensions),
        "allowNonTsExtensions": .flag(\.allowNonTsExtensions),
        "allowUmdGlobalAccess": .flag(\.allowUmdGlobalAccess),
        "allowUnreachableCode": .flag(\.allowUnreachableCode),
        "allowUnusedLabels": .flag(\.allowUnusedLabels),
        "checkJs": .flag(\.checkJs),
        "composite": .flag(\.composite),
        "emitDecoratorMetadata": .flag(\.emitDecoratorMetadata),
        "declaration": .flag(\.declaration),
        "deduplicatePackages": .flag(\.deduplicatePackages),
        "erasableSyntaxOnly": .flag(\.erasableSyntaxOnly),
        "exactOptionalPropertyTypes": .flag(\.exactOptionalPropertyTypes),
        "experimentalDecorators": .flag(\.experimentalDecorators),
        "forceConsistentCasingInFileNames": .flag(\.forceConsistentCasingInFileNames),
        "importHelpers": .flag(\.importHelpers),
        "isolatedModules": .flag(\.isolatedModules),
        "isolatedDeclarations": .flag(\.isolatedDeclarations),
        "stripInternal": .flag(\.stripInternal),
        "libReplacement": .flag(\.libReplacement),
        "suppressOutputPathCheck": .flag(\.suppressOutputPathCheck),
        "noEmit": .flag(\.noEmit),
        "noCheck": .flag(\.noCheck),
        "noErrorTruncation": .flag(\.noErrorTruncation),
        "noFallthroughCasesInSwitch": .flag(\.noFallthroughCasesInSwitch),
        "noImplicitAny": .flag(\.noImplicitAny),
        "noImplicitThis": .flag(\.noImplicitThis),
        "noImplicitReturns": .flag(\.noImplicitReturns),
        "noLib": .flag(\.noLib),
        "noPropertyAccessFromIndexSignature": .flag(\.noPropertyAccessFromIndexSignature),
        "noUncheckedIndexedAccess": .flag(\.noUncheckedIndexedAccess),
        "noEmitOnError": .flag(\.noEmitOnError),
        "noUnusedLocals": .flag(\.noUnusedLocals),
        "noUnusedParameters": .flag(\.noUnusedParameters),
        "noResolve": .flag(\.noResolve),
        "noImplicitOverride": .flag(\.noImplicitOverride),
        "noUncheckedSideEffectImports": .flag(\.noUncheckedSideEffectImports),
        "preserveConstEnums": .flag(\.preserveConstEnums),
        "preserveSymlinks": .flag(\.preserveSymlinks),
        "resolveJsonModule": .flag(\.resolveJsonModule),
        "resolvePackageJsonExports": .flag(\.resolvePackageJsonExports),
        "resolvePackageJsonImports": .flag(\.resolvePackageJsonImports),
        "disableDynamicImportExtensionRewriting": .flag(\.disableDynamicImportExtensionRewriting),
        "rewriteRelativeImportExtensions": .flag(\.rewriteRelativeImportExtensions),
        "skipLibCheck": .flag(\.skipLibCheck),
        "stableTypeOrdering": .flag(\.stableTypeOrdering),
        "strict": .flag(\.strict),
        "strictBindCallApply": .flag(\.strictBindCallApply),
        "strictBuiltinIteratorReturn": .flag(\.strictBuiltinIteratorReturn),
        "strictFunctionTypes": .flag(\.strictFunctionTypes),
        "strictNullChecks": .flag(\.strictNullChecks),
        "strictPropertyInitialization": .flag(\.strictPropertyInitialization),
        "skipDefaultLibCheck": .flag(\.skipDefaultLibCheck),
        "useDefineForClassFields": .flag(\.useDefineForClassFields),
        "useUnknownInCatchVariables": .flag(\.useUnknownInCatchVariables),
        "verbatimModuleSyntax": .flag(\.verbatimModuleSyntax),
        "allowSyntheticDefaultImports": .flag(\.allowSyntheticDefaultImports),
        "alwaysStrict": .flag(\.alwaysStrict),
        "downlevelIteration": .flag(\.downlevelIteration),
        "esModuleInterop": .flag(\.esModuleInterop),
        "noDtsResolution": .flag(\.noDtsResolution),
        "noEmitForJsFiles": .flag(\.noEmitForJsFiles),
        "ignoreDeprecations": .text(\.ignoreDeprecations),
        "jsxFactory": .text(\.jsxFactory),
        "jsxFragmentFactory": .text(\.jsxFragmentFactory),
        "jsxImportSource": .text(\.jsxImportSource),
        "declarationDir": .path(\.declarationDir),
        "outDir": .path(\.outDir),
        "project": .path(\.project),
        "reactNamespace": .text(\.reactNamespace),
        "rootDir": .path(\.rootDir),
        "baseUrl": .path(\.baseUrl),
        "outFile": .path(\.outFile),
        "configFilePath": .path(\.configFilePath),
        "pathsBasePath": .path(\.pathsBasePath),
        "generateCpuProfile": .path(\.generateCpuProfile),
        "generateTrace": .path(\.generateTrace),
        "customConditions": .list(\.customConditions),
        "lib": .list(\.lib),
        "moduleSuffixes": .list(\.moduleSuffixes),
        "rootDirs": .paths(\.rootDirs),
        "typeRoots": .paths(\.typeRoots),
        "types": .list(\.types),
        "declarationMap": .flag(\.declarationMap),
        "emitDeclarationOnly": .flag(\.emitDeclarationOnly),
        "incremental": .flag(\.incremental),
        "inlineSourceMap": .flag(\.inlineSourceMap),
        "inlineSources": .flag(\.inlineSources),
        "sourceMap": .flag(\.sourceMap),
        "mapRoot": .text(\.mapRoot),
        "sourceRoot": .text(\.sourceRoot),
        "tsBuildInfoFile": .path(\.tsBuildInfoFile),
        "paths": .mapping,
        "assumeChangesOnlyAffectDirectDependencies": .unused("boolean"),
        "diagnostics": .unused("boolean"),
        "disableReferencedProjectLoad": .unused("boolean"),
        "disableSizeLimit": .unused("boolean"),
        "disableSolutionSearching": .unused("boolean"),
        "disableSourceOfProjectReferenceRedirect": .unused("boolean"),
        "emitBOM": .unused("boolean"),
        "explainFiles": .unused("boolean"),
        "extendedDiagnostics": .unused("boolean"),
        "listEmittedFiles": .unused("boolean"),
        "listFiles": .unused("boolean"),
        "noEmitHelpers": .unused("boolean"),
        "preserveWatchOutput": .unused("boolean"),
        "pretty": .unused("boolean"),
        "removeComments": .unused("boolean"),
        "traceResolution": .unused("boolean"),
        "newLine": .unused("enum"),
        "plugins": .unused("list"),
    ]
}
