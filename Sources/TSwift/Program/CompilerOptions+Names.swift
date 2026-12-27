/// The options by the names they have on the command line and in `tsconfig.json`.
extension CompilerOptions {
    enum Option {
        case flag(ReferenceWritableKeyPath<CompilerOptions, Tristate>)
        case text(ReferenceWritableKeyPath<CompilerOptions, Text>)
        case list(ReferenceWritableKeyPath<CompilerOptions, Slice<Text>>)
        case number(ReferenceWritableKeyPath<CompilerOptions, Int>)
        /// One of a few words, in the order tsc lists them. Several may mean the same.
        case choice([(name: String, set: (CompilerOptions) -> Void)])
    }

    /// The option for a name in lowercase.
    static func option(_ name: String) -> Option? { table[name] }

    /// Sets an option from how it is written. False if it does not exist or cannot have this value.
    func set(_ name: String, to value: String) -> Bool {
        switch Self.option(name.lowercased()) {
        case .flag(let path):
            guard let flag = ["true": Tristate.true, "false": Tristate.false][value.lowercased()] else { return false }
            self[keyPath: path] = flag
        case .text(let path): self[keyPath: path] = Text(value)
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
        case nil: return false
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
        "moduleresolution": choices(\.moduleResolution, [
            "node16": .node16, "nodenext": .nodeNext, "bundler": .bundler, "classic": .classic, "node": .node10,
            "node10": .node10,
        ]),
        "moduledetection": choices(\.moduleDetection, ["auto": .auto, "legacy": .legacy, "force": .force]),
        "maxnodemodulejsdepth": .number(\.maxNodeModuleJsDepth),
        "allowjs": .flag(\.allowJs),
        "allowarbitraryextensions": .flag(\.allowArbitraryExtensions),
        "allowimportingtsextensions": .flag(\.allowImportingTsExtensions),
        "allownontsextensions": .flag(\.allowNonTsExtensions),
        "allowumdglobalaccess": .flag(\.allowUmdGlobalAccess),
        "allowunreachablecode": .flag(\.allowUnreachableCode),
        "allowunusedlabels": .flag(\.allowUnusedLabels),
        "checkjs": .flag(\.checkJs),
        "composite": .flag(\.composite),
        "emitdecoratormetadata": .flag(\.emitDecoratorMetadata),
        "declaration": .flag(\.declaration),
        "deduplicatepackages": .flag(\.deduplicatePackages),
        "erasablesyntaxonly": .flag(\.erasableSyntaxOnly),
        "exactoptionalpropertytypes": .flag(\.exactOptionalPropertyTypes),
        "experimentaldecorators": .flag(\.experimentalDecorators),
        "forceconsistentcasinginfilenames": .flag(\.forceConsistentCasingInFileNames),
        "importhelpers": .flag(\.importHelpers),
        "isolatedmodules": .flag(\.isolatedModules),
        "isolateddeclarations": .flag(\.isolatedDeclarations),
        "libreplacement": .flag(\.libReplacement),
        "noemit": .flag(\.noEmit),
        "nocheck": .flag(\.noCheck),
        "noerrortruncation": .flag(\.noErrorTruncation),
        "nofallthroughcasesinswitch": .flag(\.noFallthroughCasesInSwitch),
        "noimplicitany": .flag(\.noImplicitAny),
        "noimplicitthis": .flag(\.noImplicitThis),
        "noimplicitreturns": .flag(\.noImplicitReturns),
        "nolib": .flag(\.noLib),
        "nopropertyaccessfromindexsignature": .flag(\.noPropertyAccessFromIndexSignature),
        "nouncheckedindexedaccess": .flag(\.noUncheckedIndexedAccess),
        "noemitonerror": .flag(\.noEmitOnError),
        "nounusedlocals": .flag(\.noUnusedLocals),
        "nounusedparameters": .flag(\.noUnusedParameters),
        "noresolve": .flag(\.noResolve),
        "noimplicitoverride": .flag(\.noImplicitOverride),
        "nouncheckedsideeffectimports": .flag(\.noUncheckedSideEffectImports),
        "preserveconstenums": .flag(\.preserveConstEnums),
        "preservesymlinks": .flag(\.preserveSymlinks),
        "resolvejsonmodule": .flag(\.resolveJsonModule),
        "resolvepackagejsonexports": .flag(\.resolvePackageJsonExports),
        "resolvepackagejsonimports": .flag(\.resolvePackageJsonImports),
        "disabledynamicimportextensionrewriting": .flag(\.disableDynamicImportExtensionRewriting),
        "rewriterelativeimportextensions": .flag(\.rewriteRelativeImportExtensions),
        "skiplibcheck": .flag(\.skipLibCheck),
        "stabletypeordering": .flag(\.stableTypeOrdering),
        "strict": .flag(\.strict),
        "strictbindcallapply": .flag(\.strictBindCallApply),
        "strictbuiltiniteratorreturn": .flag(\.strictBuiltinIteratorReturn),
        "strictfunctiontypes": .flag(\.strictFunctionTypes),
        "strictnullchecks": .flag(\.strictNullChecks),
        "strictpropertyinitialization": .flag(\.strictPropertyInitialization),
        "skipdefaultlibcheck": .flag(\.skipDefaultLibCheck),
        "usedefineforclassfields": .flag(\.useDefineForClassFields),
        "useunknownincatchvariables": .flag(\.useUnknownInCatchVariables),
        "verbatimmodulesyntax": .flag(\.verbatimModuleSyntax),
        "allowsyntheticdefaultimports": .flag(\.allowSyntheticDefaultImports),
        "alwaysstrict": .flag(\.alwaysStrict),
        "downleveliteration": .flag(\.downlevelIteration),
        "esmoduleinterop": .flag(\.esModuleInterop),
        "nodtsresolution": .flag(\.noDtsResolution),
        "noemitforjsfiles": .flag(\.noEmitForJsFiles),
        "ignoredeprecations": .text(\.ignoreDeprecations),
        "jsxfactory": .text(\.jsxFactory),
        "jsxfragmentfactory": .text(\.jsxFragmentFactory),
        "jsximportsource": .text(\.jsxImportSource),
        "declarationdir": .text(\.declarationDir),
        "outdir": .text(\.outDir),
        "project": .text(\.project),
        "reactnamespace": .text(\.reactNamespace),
        "rootdir": .text(\.rootDir),
        "baseurl": .text(\.baseUrl),
        "outfile": .text(\.outFile),
        "configfilepath": .text(\.configFilePath),
        "pathsbasepath": .text(\.pathsBasePath),
        "generatecpuprofile": .text(\.generateCpuProfile),
        "generatetrace": .text(\.generateTrace),
        "customconditions": .list(\.customConditions),
        "lib": .list(\.lib),
        "modulesuffixes": .list(\.moduleSuffixes),
        "rootdirs": .list(\.rootDirs),
        "typeroots": .list(\.typeRoots),
        "types": .list(\.types),
    ]
}
