/// The options of tsc that matter for checking. Those about output only are left out.
final class CompilerOptions {
    /// Reading any text, even an empty one, needs the heap to be there.
    init() { _ = InternTable.shared }

    /// Holds the lists.
    let memory = ProgramMemory()

    var allowJs: Tristate = .unknown
    var allowArbitraryExtensions: Tristate = .unknown
    var allowImportingTsExtensions: Tristate = .unknown
    var allowNonTsExtensions: Tristate = .unknown
    var allowUmdGlobalAccess: Tristate = .unknown
    var allowUnreachableCode: Tristate = .unknown
    var allowUnusedLabels: Tristate = .unknown
    var checkJs: Tristate = .unknown
    var customConditions: Slice<Text> = .none
    var composite: Tristate = .unknown
    var emitDecoratorMetadata: Tristate = .unknown
    var declaration: Tristate = .unknown
    var declarationDir: Text = .none
    var declarationMap: Tristate = .unknown
    var emitDeclarationOnly: Tristate = .unknown
    var incremental: Tristate = .unknown
    var inlineSourceMap: Tristate = .unknown
    var inlineSources: Tristate = .unknown
    var sourceMap: Tristate = .unknown
    var mapRoot: Text = .none
    var sourceRoot: Text = .none
    var tsBuildInfoFile: Text = .none
    var deduplicatePackages: Tristate = .unknown
    var erasableSyntaxOnly: Tristate = .unknown
    var exactOptionalPropertyTypes: Tristate = .unknown
    var experimentalDecorators: Tristate = .unknown
    var forceConsistentCasingInFileNames: Tristate = .unknown
    var importHelpers: Tristate = .unknown
    var isolatedModules: Tristate = .unknown
    var isolatedDeclarations: Tristate = .unknown
    var stripInternal: Tristate = .unknown
    var ignoreDeprecations: Text = .none
    var jsx: JsxEmit = .none
    var jsxFactory: Text = .none
    var jsxFragmentFactory: Text = .none
    var jsxImportSource: Text = .none
    var lib: Slice<Text> = .none
    /// Whether `lib` was given, even if it is empty.
    var hasLib = false
    var libReplacement: Tristate = .unknown
    var module: ModuleKind = .none
    var moduleResolution: ModuleResolutionKind = .none
    var moduleDetection: ModuleDetection?
    var moduleSuffixes: Slice<Text> = .none
    /// How many packages deep JavaScript files are followed.
    var maxNodeModuleJsDepth = 0
    var noEmit: Tristate = .unknown
    /// Whether outputs may replace inputs.
    var suppressOutputPathCheck: Tristate = .unknown
    var noCheck: Tristate = .unknown
    var noErrorTruncation: Tristate = .unknown
    var noFallthroughCasesInSwitch: Tristate = .unknown
    var noImplicitAny: Tristate = .unknown
    var noImplicitThis: Tristate = .unknown
    var noImplicitReturns: Tristate = .unknown
    var noLib: Tristate = .unknown
    var noPropertyAccessFromIndexSignature: Tristate = .unknown
    var noUncheckedIndexedAccess: Tristate = .unknown
    var noEmitOnError: Tristate = .unknown
    var noUnusedLocals: Tristate = .unknown
    var noUnusedParameters: Tristate = .unknown
    var noResolve: Tristate = .unknown
    var noImplicitOverride: Tristate = .unknown
    var noUncheckedSideEffectImports: Tristate = .unknown
    var outDir: Text = .none
    /// Other places to look for module names that match a pattern, in the order they were written.
    var paths = PathMapping(entries: [])
    var preserveConstEnums: Tristate = .unknown
    var preserveSymlinks: Tristate = .unknown
    var project: Text = .none
    var resolveJsonModule: Tristate = .unknown
    var resolvePackageJsonExports: Tristate = .unknown
    var resolvePackageJsonImports: Tristate = .unknown
    var disableDynamicImportExtensionRewriting: Tristate = .unknown
    var rewriteRelativeImportExtensions: Tristate = .unknown
    var reactNamespace: Text = .none
    var rootDir: Text = .none
    var rootDirs: Slice<Text> = .none
    var skipLibCheck: Tristate = .unknown
    var stableTypeOrdering: Tristate = .unknown
    var strict: Tristate = .unknown
    var strictBindCallApply: Tristate = .unknown
    var strictBuiltinIteratorReturn: Tristate = .unknown
    var strictFunctionTypes: Tristate = .unknown
    var strictNullChecks: Tristate = .unknown
    var strictPropertyInitialization: Tristate = .unknown
    var skipDefaultLibCheck: Tristate = .unknown
    var target: ScriptTarget = .none
    var typeRoots: Slice<Text> = .none
    var types: Slice<Text> = .none
    var useDefineForClassFields: Tristate = .unknown
    var useUnknownInCatchVariables: Tristate = .unknown
    var verbatimModuleSyntax: Tristate = .unknown
    var allowSyntheticDefaultImports: Tristate = .unknown
    var alwaysStrict: Tristate = .unknown
    var baseUrl: Text = .none
    var downlevelIteration: Tristate = .unknown
    var esModuleInterop: Tristate = .unknown
    var outFile: Text = .none
    /// The configuration file that the options come from.
    var configuration: ConfigurationFile?
    var configFilePath: Text = .none
    var noDtsResolution: Tristate = .unknown
    var pathsBasePath: Text = .none
    var generateCpuProfile: Text = .none
    var generateTrace: Text = .none
    var noEmitForJsFiles: Tristate = .unknown
}

/// When a file is a module.
enum ModuleDetection: Sendable {
    /// With imports or exports, with JSX if that needs an import, or if its extension or package says so.
    case auto
    /// With imports or exports only.
    case legacy
    /// Always, except for declaration files.
    case force
}
