struct FindAncestorResult: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var `false`: Self { Self(raw: 0x0) }
    @inline(__always) static var `true`: Self { Self(raw: 0x1) }
    @inline(__always) static var quit: Self { Self(raw: 0x2) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct FunctionFlags: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var normal: Self { Self(raw: 0x0) }
    @inline(__always) static var generator: Self { Self(raw: 0x1) }
    @inline(__always) static var async: Self { Self(raw: 0x2) }
    @inline(__always) static var invalid: Self { Self(raw: 0x4) }
    @inline(__always) static var asyncGenerator: Self { Self(raw: 0x3) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct OuterExpressionKinds: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var parentheses: Self { Self(raw: 0x1) }
    @inline(__always) static var typeAssertions: Self { Self(raw: 0x2) }
    @inline(__always) static var nonNullAssertions: Self { Self(raw: 0x4) }
    @inline(__always) static var partiallyEmittedExpressions: Self { Self(raw: 0x8) }
    @inline(__always) static var expressionsWithTypeArguments: Self { Self(raw: 0x10) }
    @inline(__always) static var satisfies: Self { Self(raw: 0x20) }
    @inline(__always) static var excludeJSDocTypeAssertion: Self { Self(raw: 0x40) }
    @inline(__always) static var assignments: Self { Self(raw: 0x80) }
    @inline(__always) static var comma: Self { Self(raw: 0x100) }
    @inline(__always) static var assertions: Self { Self(raw: 0x26) }
    @inline(__always) static var all: Self { Self(raw: 0x3f) }
    @inline(__always) static var allExceptAssertionsOrExpressionsWithTypeArguments: Self { Self(raw: 0x9) }
    @inline(__always) static var expressionTypePassthrough: Self { Self(raw: 0x181) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct AssignmentKind: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var definite: Self { Self(raw: 0x1) }
    @inline(__always) static var compound: Self { Self(raw: 0x2) }
}

struct CachedTypeKind: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var literalUnionBaseType: Self { Self(raw: 0x0) }
    @inline(__always) static var indexType: Self { Self(raw: 0x1) }
    @inline(__always) static var stringIndexType: Self { Self(raw: 0x2) }
    @inline(__always) static var equivalentBaseType: Self { Self(raw: 0x3) }
    @inline(__always) static var apparentType: Self { Self(raw: 0x4) }
    @inline(__always) static var awaitedType: Self { Self(raw: 0x5) }
    @inline(__always) static var evolvingArrayType: Self { Self(raw: 0x6) }
    @inline(__always) static var arrayLiteralType: Self { Self(raw: 0x7) }
    @inline(__always) static var permissiveInstantiation: Self { Self(raw: 0x8) }
    @inline(__always) static var restrictiveInstantiation: Self { Self(raw: 0x9) }
    @inline(__always) static var restrictiveTypeParameter: Self { Self(raw: 0xa) }
    @inline(__always) static var indexedAccessForReading: Self { Self(raw: 0xb) }
    @inline(__always) static var indexedAccessForWriting: Self { Self(raw: 0xc) }
    @inline(__always) static var widened: Self { Self(raw: 0xd) }
    @inline(__always) static var regularObjectLiteral: Self { Self(raw: 0xe) }
    @inline(__always) static var promisedTypeOfPromise: Self { Self(raw: 0xf) }
    @inline(__always) static var defaultOnlyType: Self { Self(raw: 0x10) }
    @inline(__always) static var syntheticType: Self { Self(raw: 0x11) }
    @inline(__always) static var decoratorContext: Self { Self(raw: 0x12) }
    @inline(__always) static var decoratorContextStatic: Self { Self(raw: 0x13) }
    @inline(__always) static var decoratorContextPrivate: Self { Self(raw: 0x14) }
    @inline(__always) static var decoratorContextPrivateStatic: Self { Self(raw: 0x15) }
    @inline(__always) static var nonDistributedConditionalType: Self { Self(raw: 0x16) }
    @inline(__always) static var simplifiedConditionalTypeForReading: Self { Self(raw: 0x17) }
    @inline(__always) static var simplifiedConditionalTypeForWriting: Self { Self(raw: 0x18) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct CheckMode: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var normal: Self { Self(raw: 0x0) }
    @inline(__always) static var contextual: Self { Self(raw: 0x1) }
    @inline(__always) static var inferential: Self { Self(raw: 0x2) }
    @inline(__always) static var skipContextSensitive: Self { Self(raw: 0x4) }
    @inline(__always) static var skipGenericFunctions: Self { Self(raw: 0x8) }
    @inline(__always) static var isForSignatureHelp: Self { Self(raw: 0x10) }
    @inline(__always) static var restBindingElement: Self { Self(raw: 0x20) }
    @inline(__always) static var typeOnly: Self { Self(raw: 0x40) }
    @inline(__always) static var forceTuple: Self { Self(raw: 0x80) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct DeclarationMeaning: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var getAccessor: Self { Self(raw: 0x1) }
    @inline(__always) static var setAccessor: Self { Self(raw: 0x2) }
    @inline(__always) static var propertyAssignment: Self { Self(raw: 0x4) }
    @inline(__always) static var method: Self { Self(raw: 0x8) }
    @inline(__always) static var privateStatic: Self { Self(raw: 0x10) }
    @inline(__always) static var getOrSetAccessor: Self { Self(raw: 0x3) }
    @inline(__always) static var propertyAssignmentOrMethod: Self { Self(raw: 0xc) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct DeclarationSpaces: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var exportValue: Self { Self(raw: 0x1) }
    @inline(__always) static var exportType: Self { Self(raw: 0x2) }
    @inline(__always) static var exportNamespace: Self { Self(raw: 0x4) }
}

struct ExhaustiveState: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var unknown: Self { Self(raw: 0x0) }
    @inline(__always) static var computing: Self { Self(raw: 0x1) }
    @inline(__always) static var `false`: Self { Self(raw: 0x2) }
    @inline(__always) static var `true`: Self { Self(raw: 0x3) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct ExpandingFlags: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var source: Self { Self(raw: 0x1) }
    @inline(__always) static var target: Self { Self(raw: 0x2) }
    @inline(__always) static var both: Self { Self(raw: 0x3) }
}

struct ExternalEmitHelpers: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var rest: Self { Self(raw: 0x1) }
    @inline(__always) static var decorate: Self { Self(raw: 0x2) }
    @inline(__always) static var metadata: Self { Self(raw: 0x4) }
    @inline(__always) static var param: Self { Self(raw: 0x8) }
    @inline(__always) static var awaiter: Self { Self(raw: 0x10) }
    @inline(__always) static var await: Self { Self(raw: 0x20) }
    @inline(__always) static var asyncGenerator: Self { Self(raw: 0x40) }
    @inline(__always) static var asyncDelegator: Self { Self(raw: 0x80) }
    @inline(__always) static var asyncValues: Self { Self(raw: 0x100) }
    @inline(__always) static var exportStar: Self { Self(raw: 0x200) }
    @inline(__always) static var importStar: Self { Self(raw: 0x400) }
    @inline(__always) static var importDefault: Self { Self(raw: 0x800) }
    @inline(__always) static var makeTemplateObject: Self { Self(raw: 0x1000) }
    @inline(__always) static var classPrivateFieldGet: Self { Self(raw: 0x2000) }
    @inline(__always) static var classPrivateFieldSet: Self { Self(raw: 0x4000) }
    @inline(__always) static var classPrivateFieldIn: Self { Self(raw: 0x8000) }
    @inline(__always) static var setFunctionName: Self { Self(raw: 0x10000) }
    @inline(__always) static var propKey: Self { Self(raw: 0x20000) }
    @inline(__always) static var addDisposableResourceAndDisposeResources: Self { Self(raw: 0x40000) }
    @inline(__always) static var rewriteRelativeImportExtension: Self { Self(raw: 0x80000) }
    @inline(__always) static var esDecorateAndRunInitializers: Self { Self(raw: 0x2) }
    @inline(__always) static var firstEmitHelper: Self { Self(raw: 0x1) }
    @inline(__always) static var lastEmitHelper: Self { Self(raw: 0x80000) }
    @inline(__always) static var forAwaitOfIncludes: Self { Self(raw: 0x100) }
    @inline(__always) static var asyncGeneratorIncludes: Self { Self(raw: 0x60) }
    @inline(__always) static var asyncDelegatorIncludes: Self { Self(raw: 0x1a0) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct IndexKind: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var string: Self { Self(raw: 0x0) }
    @inline(__always) static var number: Self { Self(raw: 0x1) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct InferenceFlags: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var noDefault: Self { Self(raw: 0x1) }
    @inline(__always) static var anyDefault: Self { Self(raw: 0x2) }
    @inline(__always) static var skippedGenericFunction: Self { Self(raw: 0x4) }
    @inline(__always) static var noConstraintChecks: Self { Self(raw: 0x8) }
}

struct InferencePriority: FlagSet, Comparable {
    static func < (a: Self, b: Self) -> Bool { Int32(bitPattern: a.raw) < Int32(bitPattern: b.raw) }
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var nakedTypeVariable: Self { Self(raw: 0x1) }
    @inline(__always) static var speculativeTuple: Self { Self(raw: 0x2) }
    @inline(__always) static var substituteSource: Self { Self(raw: 0x4) }
    @inline(__always) static var homomorphicMappedType: Self { Self(raw: 0x8) }
    @inline(__always) static var partialHomomorphicMappedType: Self { Self(raw: 0x10) }
    @inline(__always) static var mappedTypeConstraint: Self { Self(raw: 0x20) }
    @inline(__always) static var contravariantConditional: Self { Self(raw: 0x40) }
    @inline(__always) static var returnType: Self { Self(raw: 0x80) }
    @inline(__always) static var literalKeyof: Self { Self(raw: 0x100) }
    @inline(__always) static var noConstraints: Self { Self(raw: 0x200) }
    @inline(__always) static var alwaysStrict: Self { Self(raw: 0x400) }
    @inline(__always) static var maxValue: Self { Self(raw: 0x800) }
    @inline(__always) static var circularity: Self { Self(raw: 0xffffffff) }
    @inline(__always) static var priorityImpliesCombination: Self { Self(raw: 0x1a0) }
}

struct IntersectionFlags: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var noSupertypeReduction: Self { Self(raw: 0x1) }
    @inline(__always) static var noConstraintReduction: Self { Self(raw: 0x2) }
}

struct IntersectionState: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var source: Self { Self(raw: 0x1) }
    @inline(__always) static var target: Self { Self(raw: 0x2) }
}

struct IntrinsicTypeKind: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var unknown: Self { Self(raw: 0x0) }
    @inline(__always) static var uppercase: Self { Self(raw: 0x1) }
    @inline(__always) static var lowercase: Self { Self(raw: 0x2) }
    @inline(__always) static var capitalize: Self { Self(raw: 0x3) }
    @inline(__always) static var uncapitalize: Self { Self(raw: 0x4) }
    @inline(__always) static var noInfer: Self { Self(raw: 0x5) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct IterationTypeKind: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var yield: Self { Self(raw: 0x0) }
    @inline(__always) static var `return`: Self { Self(raw: 0x1) }
    @inline(__always) static var next: Self { Self(raw: 0x2) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct IterationUse: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var allowsSyncIterablesFlag: Self { Self(raw: 0x1) }
    @inline(__always) static var allowsAsyncIterablesFlag: Self { Self(raw: 0x2) }
    @inline(__always) static var allowsStringInputFlag: Self { Self(raw: 0x4) }
    @inline(__always) static var forOfFlag: Self { Self(raw: 0x8) }
    @inline(__always) static var yieldStarFlag: Self { Self(raw: 0x10) }
    @inline(__always) static var spreadFlag: Self { Self(raw: 0x20) }
    @inline(__always) static var destructuringFlag: Self { Self(raw: 0x40) }
    @inline(__always) static var possiblyOutOfBounds: Self { Self(raw: 0x80) }
    @inline(__always) static var element: Self { Self(raw: 0x1) }
    @inline(__always) static var spread: Self { Self(raw: 0x21) }
    @inline(__always) static var destructuring: Self { Self(raw: 0x41) }
    @inline(__always) static var forOf: Self { Self(raw: 0xd) }
    @inline(__always) static var forAwaitOf: Self { Self(raw: 0xf) }
    @inline(__always) static var yieldStar: Self { Self(raw: 0x11) }
    @inline(__always) static var asyncYieldStar: Self { Self(raw: 0x13) }
    @inline(__always) static var generatorReturnType: Self { Self(raw: 0x1) }
    @inline(__always) static var asyncGeneratorReturnType: Self { Self(raw: 0x2) }
    @inline(__always) static var cacheFlags: Self { Self(raw: 0xb) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct JsxFlags: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var intrinsicNamedElement: Self { Self(raw: 0x1) }
    @inline(__always) static var intrinsicIndexedElement: Self { Self(raw: 0x2) }
    @inline(__always) static var intrinsicElement: Self { Self(raw: 0x3) }
}

struct JsxReferenceKind: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var component: Self { Self(raw: 0x0) }
    @inline(__always) static var function: Self { Self(raw: 0x1) }
    @inline(__always) static var mixed: Self { Self(raw: 0x2) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct MappedTypeModifiers: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var includeReadonly: Self { Self(raw: 0x1) }
    @inline(__always) static var excludeReadonly: Self { Self(raw: 0x2) }
    @inline(__always) static var includeOptional: Self { Self(raw: 0x4) }
    @inline(__always) static var excludeOptional: Self { Self(raw: 0x8) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct MappedTypeNameTypeKind: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var filtering: Self { Self(raw: 0x1) }
    @inline(__always) static var remapping: Self { Self(raw: 0x2) }
}

struct MemberOverrideStatus: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var needsOverride: Self { Self(raw: 0x1) }
    @inline(__always) static var hasInvalidOverride: Self { Self(raw: 0x2) }
}

struct MembersOrExportsResolutionKind: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var resolvedExports: Self { Self(raw: 0x0) }
    @inline(__always) static var resolvedMembers: Self { Self(raw: 0x1) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct MinArgumentCountFlags: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var strongArityForUntypedJS: Self { Self(raw: 0x1) }
    @inline(__always) static var voidIsNonOptional: Self { Self(raw: 0x2) }
}

struct PredicateSemantics: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var always: Self { Self(raw: 0x1) }
    @inline(__always) static var never: Self { Self(raw: 0x2) }
    @inline(__always) static var sometimes: Self { Self(raw: 0x3) }
}

struct RecursionFlags: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var source: Self { Self(raw: 0x1) }
    @inline(__always) static var target: Self { Self(raw: 0x2) }
    @inline(__always) static var both: Self { Self(raw: 0x3) }
}

struct ReferenceHint: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var unspecified: Self { Self(raw: 0x0) }
    @inline(__always) static var identifier: Self { Self(raw: 0x1) }
    @inline(__always) static var property: Self { Self(raw: 0x2) }
    @inline(__always) static var exportAssignment: Self { Self(raw: 0x3) }
    @inline(__always) static var jsx: Self { Self(raw: 0x4) }
    @inline(__always) static var exportImportEquals: Self { Self(raw: 0x5) }
    @inline(__always) static var exportSpecifier: Self { Self(raw: 0x6) }
    @inline(__always) static var decorator: Self { Self(raw: 0x7) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct RelationComparisonResult: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var succeeded: Self { Self(raw: 0x1) }
    @inline(__always) static var failed: Self { Self(raw: 0x2) }
    @inline(__always) static var reportsUnmeasurable: Self { Self(raw: 0x8) }
    @inline(__always) static var reportsUnreliable: Self { Self(raw: 0x10) }
    @inline(__always) static var complexityOverflow: Self { Self(raw: 0x20) }
    @inline(__always) static var reportsMask: Self { Self(raw: 0x18) }
    @inline(__always) static var overflow: Self { Self(raw: 0x20) }
}

struct SignatureCheckMode: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var bivariantCallback: Self { Self(raw: 0x1) }
    @inline(__always) static var strictCallback: Self { Self(raw: 0x2) }
    @inline(__always) static var ignoreReturnTypes: Self { Self(raw: 0x4) }
    @inline(__always) static var strictArity: Self { Self(raw: 0x8) }
    @inline(__always) static var strictTopSignature: Self { Self(raw: 0x10) }
    @inline(__always) static var callback: Self { Self(raw: 0x3) }
}

struct SignatureKind: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var call: Self { Self(raw: 0x0) }
    @inline(__always) static var construct: Self { Self(raw: 0x1) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct SymbolFormatFlags: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var writeTypeParametersOrArguments: Self { Self(raw: 0x1) }
    @inline(__always) static var useOnlyExternalAliasing: Self { Self(raw: 0x2) }
    @inline(__always) static var allowAnyNodeKind: Self { Self(raw: 0x4) }
    @inline(__always) static var useAliasDefinedOutsideCurrentScope: Self { Self(raw: 0x8) }
    @inline(__always) static var writeComputedProps: Self { Self(raw: 0x10) }
    @inline(__always) static var doNotIncludeSymbolChain: Self { Self(raw: 0x20) }
}

struct TypeFacts: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var typeofEQString: Self { Self(raw: 0x1) }
    @inline(__always) static var typeofEQNumber: Self { Self(raw: 0x2) }
    @inline(__always) static var typeofEQBigInt: Self { Self(raw: 0x4) }
    @inline(__always) static var typeofEQBoolean: Self { Self(raw: 0x8) }
    @inline(__always) static var typeofEQSymbol: Self { Self(raw: 0x10) }
    @inline(__always) static var typeofEQObject: Self { Self(raw: 0x20) }
    @inline(__always) static var typeofEQFunction: Self { Self(raw: 0x40) }
    @inline(__always) static var typeofEQHostObject: Self { Self(raw: 0x80) }
    @inline(__always) static var typeofNEString: Self { Self(raw: 0x100) }
    @inline(__always) static var typeofNENumber: Self { Self(raw: 0x200) }
    @inline(__always) static var typeofNEBigInt: Self { Self(raw: 0x400) }
    @inline(__always) static var typeofNEBoolean: Self { Self(raw: 0x800) }
    @inline(__always) static var typeofNESymbol: Self { Self(raw: 0x1000) }
    @inline(__always) static var typeofNEObject: Self { Self(raw: 0x2000) }
    @inline(__always) static var typeofNEFunction: Self { Self(raw: 0x4000) }
    @inline(__always) static var typeofNEHostObject: Self { Self(raw: 0x8000) }
    @inline(__always) static var eqUndefined: Self { Self(raw: 0x10000) }
    @inline(__always) static var eqNull: Self { Self(raw: 0x20000) }
    @inline(__always) static var eqUndefinedOrNull: Self { Self(raw: 0x40000) }
    @inline(__always) static var neUndefined: Self { Self(raw: 0x80000) }
    @inline(__always) static var neNull: Self { Self(raw: 0x100000) }
    @inline(__always) static var neUndefinedOrNull: Self { Self(raw: 0x200000) }
    @inline(__always) static var truthy: Self { Self(raw: 0x400000) }
    @inline(__always) static var falsy: Self { Self(raw: 0x800000) }
    @inline(__always) static var isUndefined: Self { Self(raw: 0x1000000) }
    @inline(__always) static var isNull: Self { Self(raw: 0x2000000) }
    @inline(__always) static var isUndefinedOrNull: Self { Self(raw: 0x3000000) }
    @inline(__always) static var all: Self { Self(raw: 0x7ffffff) }
    @inline(__always) static var baseStringStrictFacts: Self { Self(raw: 0x38fe01) }
    @inline(__always) static var baseStringFacts: Self { Self(raw: 0xbffe01) }
    @inline(__always) static var stringStrictFacts: Self { Self(raw: 0xf8fe01) }
    @inline(__always) static var stringFacts: Self { Self(raw: 0xfffe01) }
    @inline(__always) static var emptyStringStrictFacts: Self { Self(raw: 0xb8fe01) }
    @inline(__always) static var emptyStringFacts: Self { Self(raw: 0xbffe01) }
    @inline(__always) static var nonEmptyStringStrictFacts: Self { Self(raw: 0x78fe01) }
    @inline(__always) static var nonEmptyStringFacts: Self { Self(raw: 0xfffe01) }
    @inline(__always) static var baseNumberStrictFacts: Self { Self(raw: 0x38fd02) }
    @inline(__always) static var baseNumberFacts: Self { Self(raw: 0xbffd02) }
    @inline(__always) static var numberStrictFacts: Self { Self(raw: 0xf8fd02) }
    @inline(__always) static var numberFacts: Self { Self(raw: 0xfffd02) }
    @inline(__always) static var zeroNumberStrictFacts: Self { Self(raw: 0xb8fd02) }
    @inline(__always) static var zeroNumberFacts: Self { Self(raw: 0xbffd02) }
    @inline(__always) static var nonZeroNumberStrictFacts: Self { Self(raw: 0x78fd02) }
    @inline(__always) static var nonZeroNumberFacts: Self { Self(raw: 0xfffd02) }
    @inline(__always) static var baseBigIntStrictFacts: Self { Self(raw: 0x38fb04) }
    @inline(__always) static var baseBigIntFacts: Self { Self(raw: 0xbffb04) }
    @inline(__always) static var bigIntStrictFacts: Self { Self(raw: 0xf8fb04) }
    @inline(__always) static var bigIntFacts: Self { Self(raw: 0xfffb04) }
    @inline(__always) static var zeroBigIntStrictFacts: Self { Self(raw: 0xb8fb04) }
    @inline(__always) static var zeroBigIntFacts: Self { Self(raw: 0xbffb04) }
    @inline(__always) static var nonZeroBigIntStrictFacts: Self { Self(raw: 0x78fb04) }
    @inline(__always) static var nonZeroBigIntFacts: Self { Self(raw: 0xfffb04) }
    @inline(__always) static var baseBooleanStrictFacts: Self { Self(raw: 0x38f708) }
    @inline(__always) static var baseBooleanFacts: Self { Self(raw: 0xbff708) }
    @inline(__always) static var booleanStrictFacts: Self { Self(raw: 0xf8f708) }
    @inline(__always) static var booleanFacts: Self { Self(raw: 0xfff708) }
    @inline(__always) static var falseStrictFacts: Self { Self(raw: 0xb8f708) }
    @inline(__always) static var falseFacts: Self { Self(raw: 0xbff708) }
    @inline(__always) static var trueStrictFacts: Self { Self(raw: 0x78f708) }
    @inline(__always) static var trueFacts: Self { Self(raw: 0xfff708) }
    @inline(__always) static var symbolStrictFacts: Self { Self(raw: 0x78ef10) }
    @inline(__always) static var symbolFacts: Self { Self(raw: 0xffef10) }
    @inline(__always) static var objectStrictFacts: Self { Self(raw: 0x785fa0) }
    @inline(__always) static var objectFacts: Self { Self(raw: 0xff5fa0) }
    @inline(__always) static var functionStrictFacts: Self { Self(raw: 0x783fc0) }
    @inline(__always) static var functionFacts: Self { Self(raw: 0xff3fc0) }
    @inline(__always) static var voidFacts: Self { Self(raw: 0x95ff00) }
    @inline(__always) static var undefinedFacts: Self { Self(raw: 0x195ff00) }
    @inline(__always) static var nullFacts: Self { Self(raw: 0x28edf20) }
    @inline(__always) static var emptyObjectStrictFacts: Self { Self(raw: 0x4f8ffff) }
    @inline(__always) static var emptyObjectFacts: Self { Self(raw: 0x4ffffff) }
    @inline(__always) static var unknownFacts: Self { Self(raw: 0x4ffffff) }
    @inline(__always) static var allTypeofNE: Self { Self(raw: 0x87f00) }
    @inline(__always) static var orFactsMask: Self { Self(raw: 0x2040) }
    @inline(__always) static var andFactsMask: Self { Self(raw: 0x7ffdfbf) }
}

struct TypeFormatFlags: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var noTruncation: Self { Self(raw: 0x1) }
    @inline(__always) static var writeArrayAsGenericType: Self { Self(raw: 0x2) }
    @inline(__always) static var generateNamesForShadowedTypeParams: Self { Self(raw: 0x4) }
    @inline(__always) static var useStructuralFallback: Self { Self(raw: 0x8) }
    @inline(__always) static var writeTypeArgumentsOfSignature: Self { Self(raw: 0x20) }
    @inline(__always) static var useFullyQualifiedType: Self { Self(raw: 0x40) }
    @inline(__always) static var suppressAnyReturnType: Self { Self(raw: 0x100) }
    @inline(__always) static var multilineObjectLiterals: Self { Self(raw: 0x400) }
    @inline(__always) static var writeClassExpressionAsTypeLiteral: Self { Self(raw: 0x800) }
    @inline(__always) static var useTypeOfFunction: Self { Self(raw: 0x1000) }
    @inline(__always) static var omitParameterModifiers: Self { Self(raw: 0x2000) }
    @inline(__always) static var useAliasDefinedOutsideCurrentScope: Self { Self(raw: 0x4000) }
    @inline(__always) static var useSingleQuotesForStringLiteralType: Self { Self(raw: 0x10000000) }
    @inline(__always) static var noTypeReduction: Self { Self(raw: 0x20000000) }
    @inline(__always) static var useInstantiationExpressions: Self { Self(raw: 0x40000000) }
    @inline(__always) static var omitThisParameter: Self { Self(raw: 0x2000000) }
    @inline(__always) static var writeCallStyleSignature: Self { Self(raw: 0x8000000) }
    @inline(__always) static var allowUniqueESSymbolType: Self { Self(raw: 0x100000) }
    @inline(__always) static var addUndefined: Self { Self(raw: 0x20000) }
    @inline(__always) static var writeArrowStyleSignature: Self { Self(raw: 0x40000) }
    @inline(__always) static var inArrayType: Self { Self(raw: 0x80000) }
    @inline(__always) static var inElementType: Self { Self(raw: 0x200000) }
    @inline(__always) static var inFirstTypeArgument: Self { Self(raw: 0x400000) }
    @inline(__always) static var inTypeAlias: Self { Self(raw: 0x800000) }
    @inline(__always) static var nodeBuilderFlagsMask: Self { Self(raw: 0x72907d6f) }
}

struct TypePredicateKind: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var this: Self { Self(raw: 0x0) }
    @inline(__always) static var identifier: Self { Self(raw: 0x1) }
    @inline(__always) static var assertsThis: Self { Self(raw: 0x2) }
    @inline(__always) static var assertsIdentifier: Self { Self(raw: 0x3) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct TypeSystemPropertyName: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var type: Self { Self(raw: 0x0) }
    @inline(__always) static var resolvedBaseConstructorType: Self { Self(raw: 0x1) }
    @inline(__always) static var declaredType: Self { Self(raw: 0x2) }
    @inline(__always) static var resolvedReturnType: Self { Self(raw: 0x3) }
    @inline(__always) static var resolvedBaseConstraint: Self { Self(raw: 0x4) }
    @inline(__always) static var resolvedTypeArguments: Self { Self(raw: 0x5) }
    @inline(__always) static var resolvedBaseTypes: Self { Self(raw: 0x6) }
    @inline(__always) static var writeType: Self { Self(raw: 0x7) }
    @inline(__always) static var initializerIsUndefined: Self { Self(raw: 0x8) }
    @inline(__always) static var aliasTarget: Self { Self(raw: 0x9) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct UnionReduction: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var literal: Self { Self(raw: 0x1) }
    @inline(__always) static var subtype: Self { Self(raw: 0x2) }
}

struct UnusedKind: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var local: Self { Self(raw: 0x0) }
    @inline(__always) static var parameter: Self { Self(raw: 0x1) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct WideningKind: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var normal: Self { Self(raw: 0x0) }
    @inline(__always) static var functionReturn: Self { Self(raw: 0x1) }
    @inline(__always) static var generatorNext: Self { Self(raw: 0x2) }
    @inline(__always) static var generatorYield: Self { Self(raw: 0x3) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct PropertyNameNodeKind: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var identifier: Self { Self(raw: 0x0) }
    @inline(__always) static var numericLiteral: Self { Self(raw: 0x1) }
    @inline(__always) static var stringLiteral: Self { Self(raw: 0x2) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct ThisAssignmentDeclarationKind: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var typed: Self { Self(raw: 0x1) }
    @inline(__always) static var constructor: Self { Self(raw: 0x2) }
    @inline(__always) static var method: Self { Self(raw: 0x3) }
}

struct JsxEmit: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var preserve: Self { Self(raw: 0x1) }
    @inline(__always) static var react: Self { Self(raw: 0x2) }
    @inline(__always) static var reactNative: Self { Self(raw: 0x3) }
    @inline(__always) static var reactJSX: Self { Self(raw: 0x4) }
    @inline(__always) static var reactJSXDev: Self { Self(raw: 0x5) }
}

struct ModuleKind: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var commonJS: Self { Self(raw: 0x1) }
    @inline(__always) static var amd: Self { Self(raw: 0x2) }
    @inline(__always) static var umd: Self { Self(raw: 0x3) }
    @inline(__always) static var system: Self { Self(raw: 0x4) }
    @inline(__always) static var es2015: Self { Self(raw: 0x5) }
    @inline(__always) static var es2020: Self { Self(raw: 0x6) }
    @inline(__always) static var es2022: Self { Self(raw: 0x7) }
    @inline(__always) static var esNext: Self { Self(raw: 0x63) }
    @inline(__always) static var node16: Self { Self(raw: 0x64) }
    @inline(__always) static var node18: Self { Self(raw: 0x65) }
    @inline(__always) static var node20: Self { Self(raw: 0x66) }
    @inline(__always) static var nodeNext: Self { Self(raw: 0xc7) }
    @inline(__always) static var preserve: Self { Self(raw: 0xc8) }
}

struct ModuleResolutionKind: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var unknown: Self { Self(raw: 0x0) }
    @inline(__always) static var classic: Self { Self(raw: 0x1) }
    @inline(__always) static var node10: Self { Self(raw: 0x2) }
    @inline(__always) static var node16: Self { Self(raw: 0x3) }
    @inline(__always) static var nodeNext: Self { Self(raw: 0x63) }
    @inline(__always) static var bundler: Self { Self(raw: 0x64) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct Tristate: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var unknown: Self { Self(raw: 0x0) }
    @inline(__always) static var `false`: Self { Self(raw: 0x1) }
    @inline(__always) static var `true`: Self { Self(raw: 0x2) }
    @inline(__always) static var none: Self { Self(raw: 0) }
}

struct NodeBuilderFlags: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var noTruncation: Self { Self(raw: 0x1) }
    @inline(__always) static var writeArrayAsGenericType: Self { Self(raw: 0x2) }
    @inline(__always) static var generateNamesForShadowedTypeParams: Self { Self(raw: 0x4) }
    @inline(__always) static var useStructuralFallback: Self { Self(raw: 0x8) }
    @inline(__always) static var forbidIndexedAccessSymbolReferences: Self { Self(raw: 0x10) }
    @inline(__always) static var writeTypeArgumentsOfSignature: Self { Self(raw: 0x20) }
    @inline(__always) static var useFullyQualifiedType: Self { Self(raw: 0x40) }
    @inline(__always) static var useOnlyExternalAliasing: Self { Self(raw: 0x80) }
    @inline(__always) static var suppressAnyReturnType: Self { Self(raw: 0x100) }
    @inline(__always) static var writeTypeParametersInQualifiedName: Self { Self(raw: 0x200) }
    @inline(__always) static var multilineObjectLiterals: Self { Self(raw: 0x400) }
    @inline(__always) static var writeClassExpressionAsTypeLiteral: Self { Self(raw: 0x800) }
    @inline(__always) static var useTypeOfFunction: Self { Self(raw: 0x1000) }
    @inline(__always) static var omitParameterModifiers: Self { Self(raw: 0x2000) }
    @inline(__always) static var useAliasDefinedOutsideCurrentScope: Self { Self(raw: 0x4000) }
    @inline(__always) static var useSingleQuotesForStringLiteralType: Self { Self(raw: 0x10000000) }
    @inline(__always) static var noTypeReduction: Self { Self(raw: 0x20000000) }
    @inline(__always) static var useInstantiationExpressions: Self { Self(raw: 0x40000000) }
    @inline(__always) static var omitThisParameter: Self { Self(raw: 0x2000000) }
    @inline(__always) static var writeCallStyleSignature: Self { Self(raw: 0x8000000) }
    @inline(__always) static var allowThisInObjectLiteral: Self { Self(raw: 0x8000) }
    @inline(__always) static var allowQualifiedNameInPlaceOfIdentifier: Self { Self(raw: 0x10000) }
    @inline(__always) static var allowAnonymousIdentifier: Self { Self(raw: 0x20000) }
    @inline(__always) static var allowEmptyUnionOrIntersection: Self { Self(raw: 0x40000) }
    @inline(__always) static var allowEmptyTuple: Self { Self(raw: 0x80000) }
    @inline(__always) static var allowUniqueESSymbolType: Self { Self(raw: 0x100000) }
    @inline(__always) static var allowEmptyIndexInfoType: Self { Self(raw: 0x200000) }
    @inline(__always) static var allowNodeModulesRelativePaths: Self { Self(raw: 0x4000000) }
    @inline(__always) static var ignoreErrors: Self { Self(raw: 0x42f8000) }
    @inline(__always) static var inObjectTypeLiteral: Self { Self(raw: 0x400000) }
    @inline(__always) static var inTypeAlias: Self { Self(raw: 0x800000) }
    @inline(__always) static var inInitialEntityName: Self { Self(raw: 0x1000000) }
}

struct NodeBuilderInternalFlags: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static var none: Self { Self(raw: 0x0) }
    @inline(__always) static var writeComputedProps: Self { Self(raw: 0x1) }
    @inline(__always) static var noSyntacticPrinter: Self { Self(raw: 0x2) }
    @inline(__always) static var doNotIncludeSymbolChain: Self { Self(raw: 0x4) }
    @inline(__always) static var allowUnresolvedNames: Self { Self(raw: 0x8) }
    @inline(__always) static var rewriteModuleSpecifiers: Self { Self(raw: 0x10) }
}

struct MemberInfo: Handle {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var missedProperties: Slice<Text> {
        get { Slice<Text>(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var baseTypeName: Text {
        get { Text(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    @inline(__always) var typeName: Text {
        get { Text(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }

    static let slotCount = 3

    static func make(missedProperties: Slice<Text> = .init(slot: 0), baseTypeName: Text = .init(slot: 0), typeName: Text = .init(slot: 0)) -> Self {
        let raw = CurrentArena.allocate(slots: 3)
        Heap.store(raw, 0, missedProperties.slot)
        Heap.store(raw, 1, baseTypeName.slot)
        Heap.store(raw, 2, typeName.slot)
        return Self(raw: raw)
    }
}

/// A type that is being worked out, for finding circles.
struct TypeResolution {
    let target: Entity
    let propertyName: TypeSystemPropertyName
    var result: Bool
}

struct ContextualInfo {
    var node: Node = .none
    var t: Type = .none
    var isCache: Bool = false
}

struct InferenceContextInfo {
    var node: Node = .none
    var context: InferenceContext = .none
}

struct EnumLiteralKey: MapKey {
    var enumSymbol: Symbol = .none
    var value: LiteralValue = .none

    var keyBits: UInt64 {
        var bits = TypeKey()
        bits.add(enumSymbol)
        bits.add(value)
        return bits.value
    }
}

struct EnumRelationKey: MapKey {
    var sourceId: Int = 0
    var targetId: Int = 0

    var keyBits: UInt64 {
        var bits = TypeKey()
        bits.add(sourceId)
        bits.add(targetId)
        return bits.value
    }
}

struct CachedTypeKey: MapKey {
    var kind: CachedTypeKind = .none
    var typeId: Int = 0

    var keyBits: UInt64 {
        var bits = TypeKey()
        bits.add(kind)
        bits.add(typeId)
        return bits.value
    }
}

struct NarrowedTypeKey: MapKey {
    var t: Type = .none
    var candidate: Type = .none
    var assumeTrue: Bool = false
    var checkDerived: Bool = false

    var keyBits: UInt64 {
        var bits = TypeKey()
        bits.add(t)
        bits.add(candidate)
        bits.add(assumeTrue)
        bits.add(checkDerived)
        return bits.value
    }
}

struct UnionOfUnionKey: MapKey {
    var id1: Int = 0
    var id2: Int = 0
    var r: UnionReduction = .none
    var a: TypeKey = .none

    var keyBits: UInt64 {
        var bits = TypeKey()
        bits.add(id1)
        bits.add(id2)
        bits.add(r)
        bits.add(a)
        return bits.value
    }
}

struct CachedSignatureKey: MapKey {
    var sig: Signature = .none
    var key: TypeKey = .none

    var keyBits: UInt64 {
        var bits = TypeKey()
        bits.add(sig)
        bits.add(key)
        return bits.value
    }
}

struct StringMappingKey: MapKey {
    var s: Symbol = .none
    var t: Type = .none

    var keyBits: UInt64 {
        var bits = TypeKey()
        bits.add(s)
        bits.add(t)
        return bits.value
    }
}

struct AssignmentReducedKey: MapKey {
    var id1: Int = 0
    var id2: Int = 0

    var keyBits: UInt64 {
        var bits = TypeKey()
        bits.add(id1)
        bits.add(id2)
        return bits.value
    }
}

struct DiscriminatedContextualTypeKey: MapKey {
    var nodeId: Int = 0
    var typeId: Int = 0

    var keyBits: UInt64 {
        var bits = TypeKey()
        bits.add(nodeId)
        bits.add(typeId)
        return bits.value
    }
}

struct InstantiationExpressionKey: MapKey {
    var nodeId: Int = 0
    var typeId: Int = 0

    var keyBits: UInt64 {
        var bits = TypeKey()
        bits.add(nodeId)
        bits.add(typeId)
        return bits.value
    }
}

struct SubstitutionTypeKey: MapKey {
    var baseId: Int = 0
    var constraintId: Int = 0

    var keyBits: UInt64 {
        var bits = TypeKey()
        bits.add(baseId)
        bits.add(constraintId)
        return bits.value
    }
}

struct ReverseMappedTypeKey: MapKey {
    var sourceId: Int = 0
    var targetId: Int = 0
    var constraintId: Int = 0

    var keyBits: UInt64 {
        var bits = TypeKey()
        bits.add(sourceId)
        bits.add(targetId)
        bits.add(constraintId)
        return bits.value
    }
}

struct IterationTypesKey: MapKey {
    var typeId: Int = 0
    var use: IterationUse = .none

    var keyBits: UInt64 {
        var bits = TypeKey()
        bits.add(typeId)
        bits.add(use)
        return bits.value
    }
}

struct PropertiesTypesKey: MapKey {
    var typeId: Int = 0
    var include: TypeFlags = .none
    var includeOrigin: Bool = false

    var keyBits: UInt64 {
        var bits = TypeKey()
        bits.add(typeId)
        bits.add(include)
        bits.add(includeOrigin)
        return bits.value
    }
}

struct NonExistentPropertyKey: MapKey {
    var propNode: Node = .none
    var containingType: Type = .none
    var isUncheckedJS: Bool = false

    var keyBits: UInt64 {
        var bits = TypeKey()
        bits.add(propNode)
        bits.add(containingType)
        bits.add(isUncheckedJS)
        return bits.value
    }
}

struct FlowLoopKey: MapKey, Equatable {
    var flowNode: FlowNode = .none
    var refKey: TypeKey = .none

    var keyBits: UInt64 {
        var bits = TypeKey()
        bits.add(flowNode)
        bits.add(refKey)
        return bits.value
    }
}

struct FlowLoopInfo {
    var key: FlowLoopKey = FlowLoopKey()
    var types: Slice<Type> = .none
}

struct InferenceInfo: Handle {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    /// Type parameter for which inferences are being made
    @inline(__always) var typeParameter: Type {
        get { Type(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    /// Candidates in covariant positions in decreasing depth order
    @inline(__always) var candidates: Slice<Type> {
        get { Slice<Type>(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    /// Candidates in contravariant positions
    @inline(__always) var contraCandidates: Slice<Type> {
        get { Slice<Type>(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }
    /// Cache for resolved inferred type
    @inline(__always) var inferredType: Type {
        get { Type(slot: Heap.load(raw, 3)) }
        nonmutating set { Heap.store(raw, 3, newValue.slot) }
    }
    /// Priority of current inference set
    @inline(__always) var priority: InferencePriority {
        get { InferencePriority(slot: Heap.load(raw, 4)) }
        nonmutating set { Heap.store(raw, 4, newValue.slot) }
    }
    /// True if all inferences are to top level occurrences
    @inline(__always) var topLevel: Bool {
        get { Bool(slot: Heap.load(raw, 5)) }
        nonmutating set { Heap.store(raw, 5, newValue.slot) }
    }
    /// True if inferences are fixed
    @inline(__always) var isFixed: Bool {
        get { Bool(slot: Heap.load(raw, 6)) }
        nonmutating set { Heap.store(raw, 6, newValue.slot) }
    }
    @inline(__always) var impliedArity: Int {
        get { Int(slot: Heap.load(raw, 7)) }
        nonmutating set { Heap.store(raw, 7, newValue.slot) }
    }

    static let slotCount = 8

    static func make(typeParameter: Type = .init(slot: 0), candidates: Slice<Type> = .init(slot: 0), contraCandidates: Slice<Type> = .init(slot: 0), inferredType: Type = .init(slot: 0), priority: InferencePriority = .init(slot: 0), topLevel: Bool = .init(slot: 0), isFixed: Bool = .init(slot: 0), impliedArity: Int = .init(slot: 0)) -> Self {
        let raw = CurrentArena.allocate(slots: 8)
        Heap.store(raw, 0, typeParameter.slot)
        Heap.store(raw, 1, candidates.slot)
        Heap.store(raw, 2, contraCandidates.slot)
        Heap.store(raw, 3, inferredType.slot)
        Heap.store(raw, 4, priority.slot)
        Heap.store(raw, 5, topLevel.slot)
        Heap.store(raw, 6, isFixed.slot)
        Heap.store(raw, 7, impliedArity.slot)
        return Self(raw: raw)
    }
}

struct IntraExpressionInferenceSite: Handle {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var node: Node {
        get { Node(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var t: Type {
        get { Type(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }

    static let slotCount = 2

    static func make(node: Node = .init(slot: 0), t: Type = .init(slot: 0)) -> Self {
        let raw = CurrentArena.allocate(slots: 2)
        Heap.store(raw, 0, node.slot)
        Heap.store(raw, 1, t.slot)
        return Self(raw: raw)
    }
}

struct IterationTypes {
    var yieldType: Type = .none
    var returnType: Type = .none
    var nextType: Type = .none
}

final class IterationTypesResolver {
    var iteratorSymbolName: Text = .none
    var getGlobalIteratorType: (() -> Type)!
    var getGlobalIterableType: (() -> Type)!
    var getGlobalIterableTypeChecked: (() -> Type)!
    var getGlobalIterableIteratorType: (() -> Type)!
    var getGlobalIterableIteratorTypeChecked: (() -> Type)!
    var getGlobalIteratorObjectType: (() -> Type)!
    var getGlobalGeneratorType: (() -> Type)!
    var getGlobalBuiltinIteratorTypes: (() -> Slice<Type>)!
    var resolveIterationType: ((Type, Node) -> Type)!
    var mustHaveANextMethodDiagnostic: Message!
    var mustBeAMethodDiagnostic: Message!
    var mustHaveAValueDiagnostic: Message!

    init(iteratorSymbolName: Text = .none, getGlobalIteratorType: (() -> Type)! = nil, getGlobalIterableType: (() -> Type)! = nil, getGlobalIterableTypeChecked: (() -> Type)! = nil, getGlobalIterableIteratorType: (() -> Type)! = nil, getGlobalIterableIteratorTypeChecked: (() -> Type)! = nil, getGlobalIteratorObjectType: (() -> Type)! = nil, getGlobalGeneratorType: (() -> Type)! = nil, getGlobalBuiltinIteratorTypes: (() -> Slice<Type>)! = nil, resolveIterationType: ((Type, Node) -> Type)! = nil, mustHaveANextMethodDiagnostic: Message! = nil, mustBeAMethodDiagnostic: Message! = nil, mustHaveAValueDiagnostic: Message! = nil) {
        self.iteratorSymbolName = iteratorSymbolName
        self.getGlobalIteratorType = getGlobalIteratorType
        self.getGlobalIterableType = getGlobalIterableType
        self.getGlobalIterableTypeChecked = getGlobalIterableTypeChecked
        self.getGlobalIterableIteratorType = getGlobalIterableIteratorType
        self.getGlobalIterableIteratorTypeChecked = getGlobalIterableIteratorTypeChecked
        self.getGlobalIteratorObjectType = getGlobalIteratorObjectType
        self.getGlobalGeneratorType = getGlobalGeneratorType
        self.getGlobalBuiltinIteratorTypes = getGlobalBuiltinIteratorTypes
        self.resolveIterationType = resolveIterationType
        self.mustHaveANextMethodDiagnostic = mustHaveANextMethodDiagnostic
        self.mustBeAMethodDiagnostic = mustBeAMethodDiagnostic
        self.mustHaveAValueDiagnostic = mustHaveAValueDiagnostic
    }
}

struct WideningContext: Handle {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    /// Parent context
    @inline(__always) var parent: WideningContext {
        get { WideningContext(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    /// Name of property in parent
    @inline(__always) var propertyName: Text {
        get { Text(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    /// Types of siblings
    @inline(__always) var siblings: Slice<Type> {
        get { Slice<Type>(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }
    /// Properties occurring in sibling object literals
    @inline(__always) var resolvedProperties: Slice<Symbol> {
        get { Slice<Symbol>(slot: Heap.load(raw, 3)) }
        nonmutating set { Heap.store(raw, 3, newValue.slot) }
    }
    @inline(__always) var childContexts: Map<Text, WideningContext> {
        get { Map<Text, WideningContext>(slot: Heap.load(raw, 4)) }
        nonmutating set { Heap.store(raw, 4, newValue.slot) }
    }
    @inline(__always) var widenedTypes: Map<Type, Type> {
        get { Map<Type, Type>(slot: Heap.load(raw, 5)) }
        nonmutating set { Heap.store(raw, 5, newValue.slot) }
    }

    static let slotCount = 6

    static func make(parent: WideningContext = .init(slot: 0), propertyName: Text = .init(slot: 0), siblings: Slice<Type> = .init(slot: 0), resolvedProperties: Slice<Symbol> = .init(slot: 0), childContexts: Map<Text, WideningContext> = .init(slot: 0), widenedTypes: Map<Type, Type> = .init(slot: 0)) -> Self {
        let raw = CurrentArena.allocate(slots: 6)
        Heap.store(raw, 0, parent.slot)
        Heap.store(raw, 1, propertyName.slot)
        Heap.store(raw, 2, siblings.slot)
        Heap.store(raw, 3, resolvedProperties.slot)
        Heap.store(raw, 4, childContexts.slot)
        Heap.store(raw, 5, widenedTypes.slot)
        return Self(raw: raw)
    }
}

struct VarianceStackEntry {
    var symbol: Symbol = .none
    var typeParameters: Slice<Type> = .none
}

struct ResolvingObjectType {
    /// Type being resolved
    var t: Type = .none
    /// Instantiation mapper
    var mapper: Mapper = .none
    /// Instantiated base types
    var baseTypes: Slice<Type> = .none
    var resolvedMembers: SymbolTable = .none
}

struct InheritanceInfo: Handle {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var prop: Symbol {
        get { Symbol(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var containingType: Type {
        get { Type(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }

    static let slotCount = 2

    static func make(prop: Symbol = .init(slot: 0), containingType: Type = .init(slot: 0)) -> Self {
        let raw = CurrentArena.allocate(slots: 2)
        Heap.store(raw, 0, prop.slot)
        Heap.store(raw, 1, containingType.slot)
        return Self(raw: raw)
    }
}

struct ConstructorAccessibilityError: Handle {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var kind: ModifierFlags {
        get { ModifierFlags(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var declaringClass: Type {
        get { Type(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }

    static let slotCount = 2

    static func make(kind: ModifierFlags = .init(slot: 0), declaringClass: Type = .init(slot: 0)) -> Self {
        let raw = CurrentArena.allocate(slots: 2)
        Heap.store(raw, 0, kind.slot)
        Heap.store(raw, 1, declaringClass.slot)
        return Self(raw: raw)
    }
}

struct CallState: Handle {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var node: Node {
        get { Node(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var typeArguments: Slice<Node> {
        get { Slice<Node>(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    @inline(__always) var args: Slice<Node> {
        get { Slice<Node>(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }
    @inline(__always) var candidates: Slice<Signature> {
        get { Slice<Signature>(slot: Heap.load(raw, 3)) }
        nonmutating set { Heap.store(raw, 3, newValue.slot) }
    }
    @inline(__always) var argCheckMode: CheckMode {
        get { CheckMode(slot: Heap.load(raw, 4)) }
        nonmutating set { Heap.store(raw, 4, newValue.slot) }
    }
    @inline(__always) var isSingleNonGenericCandidate: Bool {
        get { Bool(slot: Heap.load(raw, 5)) }
        nonmutating set { Heap.store(raw, 5, newValue.slot) }
    }
    @inline(__always) var signatureHelpTrailingComma: Bool {
        get { Bool(slot: Heap.load(raw, 6)) }
        nonmutating set { Heap.store(raw, 6, newValue.slot) }
    }
    @inline(__always) var recursiveResolution: Bool {
        get { Bool(slot: Heap.load(raw, 7)) }
        nonmutating set { Heap.store(raw, 7, newValue.slot) }
    }
    @inline(__always) var candidatesForArgumentError: Slice<Signature> {
        get { Slice<Signature>(slot: Heap.load(raw, 8)) }
        nonmutating set { Heap.store(raw, 8, newValue.slot) }
    }
    @inline(__always) var candidateForArgumentArityError: Signature {
        get { Signature(slot: Heap.load(raw, 9)) }
        nonmutating set { Heap.store(raw, 9, newValue.slot) }
    }
    @inline(__always) var candidateForTypeArgumentError: Signature {
        get { Signature(slot: Heap.load(raw, 10)) }
        nonmutating set { Heap.store(raw, 10, newValue.slot) }
    }

    static let slotCount = 11

    static func make(node: Node = .init(slot: 0), typeArguments: Slice<Node> = .init(slot: 0), args: Slice<Node> = .init(slot: 0), candidates: Slice<Signature> = .init(slot: 0), argCheckMode: CheckMode = .init(slot: 0), isSingleNonGenericCandidate: Bool = .init(slot: 0), signatureHelpTrailingComma: Bool = .init(slot: 0), recursiveResolution: Bool = .init(slot: 0), candidatesForArgumentError: Slice<Signature> = .init(slot: 0), candidateForArgumentArityError: Signature = .init(slot: 0), candidateForTypeArgumentError: Signature = .init(slot: 0)) -> Self {
        let raw = CurrentArena.allocate(slots: 11)
        Heap.store(raw, 0, node.slot)
        Heap.store(raw, 1, typeArguments.slot)
        Heap.store(raw, 2, args.slot)
        Heap.store(raw, 3, candidates.slot)
        Heap.store(raw, 4, argCheckMode.slot)
        Heap.store(raw, 5, isSingleNonGenericCandidate.slot)
        Heap.store(raw, 6, signatureHelpTrailingComma.slot)
        Heap.store(raw, 7, recursiveResolution.slot)
        Heap.store(raw, 8, candidatesForArgumentError.slot)
        Heap.store(raw, 9, candidateForArgumentArityError.slot)
        Heap.store(raw, 10, candidateForTypeArgumentError.slot)
        return Self(raw: raw)
    }
}

struct ExportCollision: Handle {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var specifierText: Text {
        get { Text(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var exportsWithDuplicate: Slice<Node> {
        get { Slice<Node>(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }

    static let slotCount = 2

    static func make(specifierText: Text = .init(slot: 0), exportsWithDuplicate: Slice<Node> = .init(slot: 0)) -> Self {
        let raw = CurrentArena.allocate(slots: 2)
        Heap.store(raw, 0, specifierText.slot)
        Heap.store(raw, 1, exportsWithDuplicate.slot)
        return Self(raw: raw)
    }
}

final class TupleNormalizer {
    var c: Checker!
    var types: Slice<Type> = .none
    var infos: Slice<TupleElement> = .none
    var lastRequiredIndex: Int = 0
    var firstRestIndex: Int = 0
    var lastOptionalOrRestIndex: Int = 0

    init(c: Checker! = nil, types: Slice<Type> = .none, infos: Slice<TupleElement> = .none, lastRequiredIndex: Int = 0, firstRestIndex: Int = 0, lastOptionalOrRestIndex: Int = 0) {
        self.c = c
        self.types = types
        self.infos = infos
        self.lastRequiredIndex = lastRequiredIndex
        self.firstRestIndex = firstRestIndex
        self.lastOptionalOrRestIndex = lastOptionalOrRestIndex
    }
}

final class BaseConstraintFrame {
    var identity: Entity = Entity()
    var id: Int = 0

    init(identity: Entity = Entity(), id: Int = 0) {
        self.identity = identity
        self.id = id
    }
}

final class ObjectLiteralDiscriminator {
    var c: Checker!
    var props: Slice<Node> = .none
    var members: Slice<Symbol> = .none

    init(c: Checker! = nil, props: Slice<Node> = .none, members: Slice<Symbol> = .none) {
        self.c = c
        self.props = props
        self.members = members
    }
}

struct FlowType {
    var t: Type = .none
    var incomplete: Bool = false
}

struct SharedFlow {
    var flow: FlowNode = .none
    var flowType: FlowType = FlowType()
}

final class FlowState {
    var reference: Node = .none
    var declaredType: Type = .none
    var initialType: Type = .none
    var flowContainer: Node = .none
    var refKey: TypeKey = .none
    var depth: Int = 0
    var sharedFlowStart: Int = 0
    var reduceLabels: Slice<FlowNode> = .none
    var next: FlowState!

    init(reference: Node = .none, declaredType: Type = .none, initialType: Type = .none, flowContainer: Node = .none, refKey: TypeKey = .none, depth: Int = 0, sharedFlowStart: Int = 0, reduceLabels: Slice<FlowNode> = .none, next: FlowState! = nil) {
        self.reference = reference
        self.declaredType = declaredType
        self.initialType = initialType
        self.flowContainer = flowContainer
        self.refKey = refKey
        self.depth = depth
        self.sharedFlowStart = sharedFlowStart
        self.reduceLabels = reduceLabels
        self.next = next
    }
}

struct InferenceKey: MapKey {
    var source: Int = 0
    var target: Int = 0
    var priority: InferencePriority = .none
    var contravariant: Bool = false
    var bivariant: Bool = false

    var keyBits: UInt64 {
        var bits = TypeKey()
        bits.add(source)
        bits.add(target)
        bits.add(priority)
        bits.add(contravariant)
        bits.add(bivariant)
        return bits.value
    }
}

struct InferenceState: Handle {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var inferences: Slice<InferenceInfo> {
        get { Slice<InferenceInfo>(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var originalSource: Type {
        get { Type(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    @inline(__always) var originalTarget: Type {
        get { Type(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }
    @inline(__always) var priority: InferencePriority {
        get { InferencePriority(slot: Heap.load(raw, 3)) }
        nonmutating set { Heap.store(raw, 3, newValue.slot) }
    }
    @inline(__always) var inferencePriority: InferencePriority {
        get { InferencePriority(slot: Heap.load(raw, 4)) }
        nonmutating set { Heap.store(raw, 4, newValue.slot) }
    }
    @inline(__always) var contravariant: Bool {
        get { Bool(slot: Heap.load(raw, 5)) }
        nonmutating set { Heap.store(raw, 5, newValue.slot) }
    }
    @inline(__always) var bivariant: Bool {
        get { Bool(slot: Heap.load(raw, 6)) }
        nonmutating set { Heap.store(raw, 6, newValue.slot) }
    }
    @inline(__always) var expandingFlags: ExpandingFlags {
        get { ExpandingFlags(slot: Heap.load(raw, 7)) }
        nonmutating set { Heap.store(raw, 7, newValue.slot) }
    }
    @inline(__always) var propagationType: Type {
        get { Type(slot: Heap.load(raw, 8)) }
        nonmutating set { Heap.store(raw, 8, newValue.slot) }
    }
    @inline(__always) var visited: Map<TypeKey, InferencePriority> {
        get { Map<TypeKey, InferencePriority>(slot: Heap.load(raw, 9)) }
        nonmutating set { Heap.store(raw, 9, newValue.slot) }
    }
    @inline(__always) var sourceStack: Slice<Type> {
        get { Slice<Type>(slot: Heap.load(raw, 10)) }
        nonmutating set { Heap.store(raw, 10, newValue.slot) }
    }
    @inline(__always) var targetStack: Slice<Type> {
        get { Slice<Type>(slot: Heap.load(raw, 11)) }
        nonmutating set { Heap.store(raw, 11, newValue.slot) }
    }
    @inline(__always) var next: InferenceState {
        get { InferenceState(slot: Heap.load(raw, 12)) }
        nonmutating set { Heap.store(raw, 12, newValue.slot) }
    }

    static let slotCount = 13

    static func make(inferences: Slice<InferenceInfo> = .init(slot: 0), originalSource: Type = .init(slot: 0), originalTarget: Type = .init(slot: 0), priority: InferencePriority = .init(slot: 0), inferencePriority: InferencePriority = .init(slot: 0), contravariant: Bool = .init(slot: 0), bivariant: Bool = .init(slot: 0), expandingFlags: ExpandingFlags = .init(slot: 0), propagationType: Type = .init(slot: 0), visited: Map<TypeKey, InferencePriority> = .init(slot: 0), sourceStack: Slice<Type> = .init(slot: 0), targetStack: Slice<Type> = .init(slot: 0), next: InferenceState = .init(slot: 0)) -> Self {
        let raw = CurrentArena.allocate(slots: 13)
        Heap.store(raw, 0, inferences.slot)
        Heap.store(raw, 1, originalSource.slot)
        Heap.store(raw, 2, originalTarget.slot)
        Heap.store(raw, 3, priority.slot)
        Heap.store(raw, 4, inferencePriority.slot)
        Heap.store(raw, 5, contravariant.slot)
        Heap.store(raw, 6, bivariant.slot)
        Heap.store(raw, 7, expandingFlags.slot)
        Heap.store(raw, 8, propagationType.slot)
        Heap.store(raw, 9, visited.slot)
        Heap.store(raw, 10, sourceStack.slot)
        Heap.store(raw, 11, targetStack.slot)
        Heap.store(raw, 12, next.slot)
        return Self(raw: raw)
    }
}

struct JsxElementLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    /// Flags for the JSX element
    @inline(__always) var jsxFlags: JsxFlags {
        get { JsxFlags(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    /// Resolved element attributes type of a JSX opening-like element
    @inline(__always) var resolvedJsxElementAttributesType: Type {
        get { Type(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    /// Resolved JSX namespace symbol for this node
    @inline(__always) var jsxNamespace: Symbol {
        get { Symbol(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }
    /// Resolved module symbol the implicit JSX import of this file should refer to
    @inline(__always) var jsxImplicitImportContainer: Symbol {
        get { Symbol(slot: Heap.load(raw, 3)) }
        nonmutating set { Heap.store(raw, 3, newValue.slot) }
    }
    @inline(__always) var firstJSXTagInFile: Node {
        get { Node(slot: Heap.load(raw, 4)) }
        nonmutating set { Heap.store(raw, 4, newValue.slot) }
    }

    static let slotCount = 5
}

final class JsxElaborationElement {
    var errorNode: Node = .none
    var innerExpression: Node = .none
    var nameType: Type = .none
    var createDiagnostic: ((Node) -> Diagnostic?)!

    init(errorNode: Node = .none, innerExpression: Node = .none, nameType: Type = .none, createDiagnostic: ((Node) -> Diagnostic?)! = nil) {
        self.errorNode = errorNode
        self.innerExpression = innerExpression
        self.nameType = nameType
        self.createDiagnostic = createDiagnostic
    }
}

final class DiagnosticAndArguments {
    var message: Message!
    var arguments: [LiteralValue] = .none

    init(message: Message! = nil, arguments: [LiteralValue] = .none) {
        self.message = message
        self.arguments = arguments
    }
}

final class ErrorOutputContainer {
    var errors: [Diagnostic] = .none
    var skipLogging: Bool = false

    init(errors: [Diagnostic] = .none, skipLogging: Bool = false) {
        self.errors = errors
        self.skipLogging = skipLogging
    }
}

final class Relation {
    var results: Map<TypeKey, RelationComparisonResult> = .none

    init(results: Map<TypeKey, RelationComparisonResult> = .none) {
        self.results = results
    }
}

final class TypeDiscriminator {
    var c: Checker!
    var props: Slice<Symbol> = .none
    var isRelatedTo: ((Type, Type) -> Ternary)!

    init(c: Checker! = nil, props: Slice<Symbol> = .none, isRelatedTo: ((Type, Type) -> Ternary)! = nil) {
        self.c = c
        self.props = props
        self.isRelatedTo = isRelatedTo
    }
}

struct ErrorState {
    var errorChain: ErrorChain!
    var relatedInfo: [Diagnostic] = .none
}

final class ErrorChain {
    var next: ErrorChain!
    var message: Message!
    var args: [LiteralValue] = .none

    init(next: ErrorChain! = nil, message: Message! = nil, args: [LiteralValue] = .none) {
        self.next = next
        self.message = message
        self.args = args
    }
}

final class Relater {
    var c: Checker!
    var relation: Relation!
    var errorNode: Node = .none
    var errorChain: ErrorChain!
    var relatedInfo: [Diagnostic] = .none
    var maybeKeys: [TypeKey] = .none
    var maybeKeysSet: HandleSet<TypeKey> = .none
    var sourceStack: Slice<Type> = .none
    var targetStack: Slice<Type> = .none
    var maybeCount: Int = 0
    var sourceDepth: Int = 0
    var targetDepth: Int = 0
    var expandingFlags: ExpandingFlags = .none
    var overflow: Bool = false
    var relationCount: Int = 0
    var next: Relater!

    init(c: Checker! = nil, relation: Relation! = nil, errorNode: Node = .none, errorChain: ErrorChain! = nil, relatedInfo: [Diagnostic] = .none, maybeKeys: [TypeKey] = .none, maybeKeysSet: HandleSet<TypeKey> = .none, sourceStack: Slice<Type> = .none, targetStack: Slice<Type> = .none, maybeCount: Int = 0, sourceDepth: Int = 0, targetDepth: Int = 0, expandingFlags: ExpandingFlags = .none, overflow: Bool = false, relationCount: Int = 0, next: Relater! = nil) {
        self.c = c
        self.relation = relation
        self.errorNode = errorNode
        self.errorChain = errorChain
        self.relatedInfo = relatedInfo
        self.maybeKeys = maybeKeys
        self.maybeKeysSet = maybeKeysSet
        self.sourceStack = sourceStack
        self.targetStack = targetStack
        self.maybeCount = maybeCount
        self.sourceDepth = sourceDepth
        self.targetDepth = targetDepth
        self.expandingFlags = expandingFlags
        self.overflow = overflow
        self.relationCount = relationCount
        self.next = next
    }

    /// Ready to be used again. The lists keep their room.
    func reset(next: Relater?) {
        (relation, errorNode, errorChain, relatedInfo) = (nil, .none, nil, [])
        maybeKeys.removeAll(keepingCapacity: true)
        (sourceStack, targetStack) = (sourceStack.emptied, targetStack.emptied)
        (maybeCount, sourceDepth, targetDepth, relationCount) = (0, 0, 0, 0)
        (expandingFlags, overflow) = (.none, false)
        self.next = next
    }
}

struct AccessibleSymbolChainContext: Handle {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var symbol: Symbol {
        get { Symbol(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var enclosingDeclaration: Node {
        get { Node(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    @inline(__always) var meaning: SymbolFlags {
        get { SymbolFlags(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }
    @inline(__always) var useOnlyExternalAliasing: Bool {
        get { Bool(slot: Heap.load(raw, 3)) }
        nonmutating set { Heap.store(raw, 3, newValue.slot) }
    }
    @inline(__always) var visitedSymbolTablesMap: Map<Int, Map<Int, Bool>> {
        get { Map<Int, Map<Int, Bool>>(slot: Heap.load(raw, 4)) }
        nonmutating set { Heap.store(raw, 4, newValue.slot) }
    }

    static let slotCount = 5

    static func make(symbol: Symbol = .init(slot: 0), enclosingDeclaration: Node = .init(slot: 0), meaning: SymbolFlags = .init(slot: 0), useOnlyExternalAliasing: Bool = .init(slot: 0), visitedSymbolTablesMap: Map<Int, Map<Int, Bool>> = .init(slot: 0)) -> Self {
        let raw = CurrentArena.allocate(slots: 5)
        Heap.store(raw, 0, symbol.slot)
        Heap.store(raw, 1, enclosingDeclaration.slot)
        Heap.store(raw, 2, meaning.slot)
        Heap.store(raw, 3, useOnlyExternalAliasing.slot)
        Heap.store(raw, 4, visitedSymbolTablesMap.slot)
        return Self(raw: raw)
    }
}

struct RelationCacheSizes: Handle {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var assignable: Int {
        get { Int(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var identity: Int {
        get { Int(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    @inline(__always) var subtype: Int {
        get { Int(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }
    @inline(__always) var strictSubtype: Int {
        get { Int(slot: Heap.load(raw, 3)) }
        nonmutating set { Heap.store(raw, 3, newValue.slot) }
    }

    static let slotCount = 4

    static func make(assignable: Int = .init(slot: 0), identity: Int = .init(slot: 0), subtype: Int = .init(slot: 0), strictSubtype: Int = .init(slot: 0)) -> Self {
        let raw = CurrentArena.allocate(slots: 4)
        Heap.store(raw, 0, assignable.slot)
        Heap.store(raw, 1, identity.slot)
        Heap.store(raw, 2, subtype.slot)
        Heap.store(raw, 3, strictSubtype.slot)
        return Self(raw: raw)
    }
}

struct SymbolReferenceLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var referenceKinds: SymbolFlags {
        get { SymbolFlags(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }

    static let slotCount = 1
}

struct MappedSymbolLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    /// Key type for mapped type member
    @inline(__always) var keyType: Type {
        get { Type(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var syntheticOrigin: Symbol {
        get { Symbol(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }

    static let slotCount = 2
}

struct DeferredSymbolLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    /// Source union/intersection of a deferred type
    @inline(__always) var parent: Type {
        get { Type(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    /// Calculated list of constituents for a deferred type
    @inline(__always) var constituents: Slice<Type> {
        get { Slice<Type>(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    @inline(__always) var writeConstituents: Slice<Type> {
        get { Slice<Type>(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }

    static let slotCount = 3
}

struct AliasSymbolLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    /// Immediate target of an alias. May be another alias. Do not access directly, use `checker.getImmediateAliasedSymbol` instead.
    @inline(__always) var immediateTarget: Symbol {
        get { Symbol(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    /// Resolved (non-alias) target of an alias
    @inline(__always) var aliasTarget: Symbol {
        get { Symbol(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    /// True if alias symbol has been referenced as a value that can be emitted
    @inline(__always) var referenced: Bool {
        get { Bool(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }
    @inline(__always) var typeOnlyDeclaration: Node {
        get { Node(slot: Heap.load(raw, 3)) }
        nonmutating set { Heap.store(raw, 3, newValue.slot) }
    }

    static let slotCount = 4
}

struct ModuleSymbolLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    /// Resolved exports of module or combined early- and late-bound static members of a class.
    @inline(__always) var resolvedExports: SymbolTable {
        get { SymbolTable(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    /// Set on a module symbol when some of its exports were resolved through a 'export type * from "mod"' declaration
    @inline(__always) var typeOnlyExportStarMap: Map<Text, Node> {
        get { Map<Text, Node>(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    @inline(__always) var exportsChecked: Bool {
        get { Bool(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }

    static let slotCount = 3
}

struct ReverseMappedSymbolLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var propertyType: Type {
        get { Type(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    /// References a mapped type
    @inline(__always) var mappedType: Type {
        get { Type(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    @inline(__always) var constraintType: Type {
        get { Type(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }

    static let slotCount = 3
}

struct LateBoundLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var lateSymbol: Symbol {
        get { Symbol(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }

    static let slotCount = 1
}

struct ExportTypeLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    /// Target symbol
    @inline(__always) var target: Symbol {
        get { Symbol(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var originatingImport: Node {
        get { Node(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }

    static let slotCount = 2
}

struct TypeAliasLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var declaredType: Type {
        get { Type(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    /// Type parameters of type alias (undefined if non-generic)
    @inline(__always) var typeParameters: Slice<Type> {
        get { Slice<Type>(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    /// Instantiations of generic type alias (undefined if non-generic)
    @inline(__always) var instantiations: Map<TypeKey, Type> {
        get { Map<TypeKey, Type>(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }
    @inline(__always) var isConstructorDeclaredProperty: Bool {
        get { Bool(slot: Heap.load(raw, 3)) }
        nonmutating set { Heap.store(raw, 3, newValue.slot) }
    }

    static let slotCount = 4
}

struct DeclaredTypeLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var declaredType: Type {
        get { Type(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var interfaceChecked: Bool {
        get { Bool(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    @inline(__always) var indexSignaturesChecked: Bool {
        get { Bool(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }
    @inline(__always) var typeParametersChecked: Bool {
        get { Bool(slot: Heap.load(raw, 3)) }
        nonmutating set { Heap.store(raw, 3, newValue.slot) }
    }
    @inline(__always) var enumChecked: Bool {
        get { Bool(slot: Heap.load(raw, 4)) }
        nonmutating set { Heap.store(raw, 4, newValue.slot) }
    }

    static let slotCount = 5
}

struct SwitchStatementLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    /// Switch statement exhaustiveness
    @inline(__always) var exhaustiveState: ExhaustiveState {
        get { ExhaustiveState(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var switchTypesComputed: Bool {
        get { Bool(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    @inline(__always) var witnessesComputed: Bool {
        get { Bool(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }
    @inline(__always) var switchTypes: Slice<Type> {
        get { Slice<Type>(slot: Heap.load(raw, 3)) }
        nonmutating set { Heap.store(raw, 3, newValue.slot) }
    }
    @inline(__always) var witnesses: Slice<Text> {
        get { Slice<Text>(slot: Heap.load(raw, 4)) }
        nonmutating set { Heap.store(raw, 4, newValue.slot) }
    }

    static let slotCount = 5
}

struct ArrayLiteralLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var indicesComputed: Bool {
        get { Bool(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    /// Index of first spread expression (or -1 if none)
    @inline(__always) var firstSpreadIndex: Int {
        get { Int(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    @inline(__always) var lastSpreadIndex: Int {
        get { Int(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }

    static let slotCount = 3
}

struct SpreadLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    /// Left source for synthetic spread property
    @inline(__always) var leftSpread: Symbol {
        get { Symbol(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var rightSpread: Symbol {
        get { Symbol(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }

    static let slotCount = 2
}

struct VarianceLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var variances: Slice<VarianceFlags> {
        get { Slice<VarianceFlags>(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }

    static let slotCount = 1
}

struct MarkedAssignmentSymbolLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var lastAssignmentPos: Int {
        get { Int(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var hasDefiniteAssignment: Bool {
        get { Bool(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }

    static let slotCount = 2
}

struct AccessibleChainCacheKey: MapKey {
    var useOnlyExternalAliasing: Bool = false
    var location: Node = .none
    var meaning: SymbolFlags = .none

    var keyBits: UInt64 {
        var bits = TypeKey()
        bits.add(useOnlyExternalAliasing)
        bits.add(location)
        bits.add(meaning)
        return bits.value
    }
}

struct ContainingSymbolLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    /// Symbols of nodes which which logically contain this one, cached by file the request is made within
    @inline(__always) var extendedContainersByFile: Map<Int, Slice<Symbol>> {
        get { Map<Int, Slice<Symbol>>(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    /// Containers (other than the parent) which this symbol is aliased in
    @inline(__always) var extendedContainers: Slice<Symbol> {
        get { Slice<Symbol>(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    @inline(__always) var accessibleChainCache: Map<AccessibleChainCacheKey, Slice<Symbol>> {
        get { Map<AccessibleChainCacheKey, Slice<Symbol>>(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }

    static let slotCount = 3
}

struct ComputedNameNodeLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    /// If the node has a computable name
    @inline(__always) var hasName: Tristate {
        get { Tristate(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var name: Text {
        get { Text(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }

    static let slotCount = 2
}

struct AssertionLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var exprType: Type {
        get { Type(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }

    static let slotCount = 1
}

struct SourceFileLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var typeChecked: Bool {
        get { Bool(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var unusedChecked: Bool {
        get { Bool(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    @inline(__always) var externalHelpersModule: Symbol {
        get { Symbol(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }
    @inline(__always) var requestedExternalEmitHelpers: ExternalEmitHelpers {
        get { ExternalEmitHelpers(slot: Heap.load(raw, 3)) }
        nonmutating set { Heap.store(raw, 3, newValue.slot) }
    }
    @inline(__always) var deferredNodes: HandleSet<Node> {
        get { HandleSet<Node>(slot: Heap.load(raw, 4)) }
        nonmutating set { Heap.store(raw, 4, newValue.slot) }
    }
    @inline(__always) var identifierCheckNodes: Slice<Node> {
        get { Slice<Node>(slot: Heap.load(raw, 5)) }
        nonmutating set { Heap.store(raw, 5, newValue.slot) }
    }
    @inline(__always) var localJsxNamespace: Text {
        get { Text(slot: Heap.load(raw, 6)) }
        nonmutating set { Heap.store(raw, 6, newValue.slot) }
    }
    @inline(__always) var localJsxFragmentNamespace: Text {
        get { Text(slot: Heap.load(raw, 7)) }
        nonmutating set { Heap.store(raw, 7, newValue.slot) }
    }
    @inline(__always) var localJsxFactory: Node {
        get { Node(slot: Heap.load(raw, 8)) }
        nonmutating set { Heap.store(raw, 8, newValue.slot) }
    }
    @inline(__always) var localJsxFragmentFactory: Node {
        get { Node(slot: Heap.load(raw, 9)) }
        nonmutating set { Heap.store(raw, 9, newValue.slot) }
    }
    @inline(__always) var jsxFragmentType: Type {
        get { Type(slot: Heap.load(raw, 10)) }
        nonmutating set { Heap.store(raw, 10, newValue.slot) }
    }

    static let slotCount = 11
}

final class TemporaryTypeSet {
    var values: Slice<Type> {
        get { orderedSet.values }
        set { orderedSet.values = newValue }
    }
    var orderedSet = OrderedSet<Type>()
    var inline: Slice<Type> = .none
    var next: TemporaryTypeSet!

    init(inline: Slice<Type> = .none, next: TemporaryTypeSet! = nil) {
        self.inline = inline
        self.next = next
    }
}

struct TemporaryPropertyCounts: Handle {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var entries: Slice<PropertyCount> {
        get { Slice<PropertyCount>(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var indices: Map<Text, Int> {
        get { Map<Text, Int>(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    @inline(__always) var next: TemporaryPropertyCounts {
        get { TemporaryPropertyCounts(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }

    static let slotCount = 3

    static func make(entries: Slice<PropertyCount> = .init(slot: 0), indices: Map<Text, Int> = .init(slot: 0), next: TemporaryPropertyCounts = .init(slot: 0)) -> Self {
        let raw = CurrentArena.allocate(slots: 3)
        Heap.store(raw, 0, entries.slot)
        Heap.store(raw, 1, indices.slot)
        Heap.store(raw, 2, next.slot)
        return Self(raw: raw)
    }
}

struct PropertyCount: Handle {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var name: Text {
        get { Text(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var count: Int {
        get { Int(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }

    static let slotCount = 2

    static func make(name: Text = .init(slot: 0), count: Int = .init(slot: 0)) -> Self {
        let raw = CurrentArena.allocate(slots: 2)
        Heap.store(raw, 0, name.slot)
        Heap.store(raw, 1, count.slot)
        return Self(raw: raw)
    }
}

struct FeatureMapEntry: Handle {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var lib: Text {
        get { Text(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    @inline(__always) var props: Slice<Text> {
        get { Slice<Text>(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }

    static let slotCount = 2

    static func make(lib: Text = .init(slot: 0), props: Slice<Text> = .init(slot: 0)) -> Self {
        let raw = CurrentArena.allocate(slots: 2)
        Heap.store(raw, 0, lib.slot)
        Heap.store(raw, 1, props.slot)
        return Self(raw: raw)
    }
}

final class Checker {
    /// For scanning source again, to say where an error is.
    let scanCache = TextCache()
    var jsDocCommentsByFile: [SourceFileNode: [Node: Slice<Node>]] = [:]
    let results = Results()
    let arena = UnsafeMutablePointer<Arena>.allocate(capacity: 1)
    var factory: NodeFactory
    var typeCount = 0
    var signatureCount = 0
    var symbolCount = 0
    /// For mappers and inferences, which refer to functions by number.
    var deferredTargets: [[() -> Type]] = []
    var comparers: [(Type, Type, Bool) -> Ternary] = []

    /// Empty. Use `init(program)`.
    fileprivate(set) var id: UInt32 = 0

    init() {
        arena.initialize(to: Arena())
        factory = NodeFactory(in: .none, isForFile: false)
    }

    deinit {
        ChunkPool.shared.give(factory.arena.finish().used)
        ChunkPool.shared.give(arena.pointee.finish().used)
        arena.deinitialize(count: 1)
        arena.deallocate()
    }

    var program: Program!
    var compilerOptions: CompilerOptions!
    var files: Slice<SourceFileNode> = .none
    var fileIndexMap: Map<SourceFileNode, Int> = .none
    var totalInstantiationCount: UInt32 = 0
    var instantiationCount: UInt32 = 0
    var memberLayoutCount: UInt32 = 0
    var instantiationStack: Slice<Type> = .none
    var conditionalConstraintDepth: UInt32 = 0
    var inlineLevel: Int = 0
    var serializationLevel: Int = 0
    /// Made when the first type has to be written.
    var nodeBuilder: NodeBuilder?
    var externalModuleContainers: ExternalModuleContainerIndex?
    var currentNode: Node = .none
    var varianceTypeParameter: Type = .none
    var languageVersion: ScriptTarget = .none
    var moduleKind: ModuleKind = .none
    var moduleResolutionKind: ModuleResolutionKind = .none
    var isInferencePartiallyBlocked: Bool = false
    var legacyDecorators: Bool = false
    var emitStandardClassFields: Bool = false
    var strictNullChecks: Bool = false
    var strictFunctionTypes: Bool = false
    var strictBindCallApply: Bool = false
    var strictPropertyInitialization: Bool = false
    var strictBuiltinIteratorReturn: Bool = false
    var noImplicitAny: Bool = false
    var noImplicitThis: Bool = false
    var useUnknownInCatchVariables: Bool = false
    var exactOptionalPropertyTypes: Bool = false
    var canCollectSymbolAliasAccessibilityData: Bool = false
    var wasCanceled: Bool = false
    var arrayVariances: Slice<VarianceFlags> = .none
    var globals: SymbolTable = .none
    var stringLiteralTypes: Map<Text, Type> = .none
    var numberLiteralTypes: Map<Double, Type> = .none
    var nanType: Type = .none
    var bigintLiteralTypes: Map<BigIntText, Type> = .none
    var enumLiteralTypes: Map<EnumLiteralKey, Type> = .none
    var enumNaNLiteralTypes: Map<Symbol, Type> = .none
    var indexedAccessTypes: Map<TypeKey, Type> = .none
    var templateLiteralTypes: Map<TypeKey, Type> = .none
    var stringMappingTypes: Map<StringMappingKey, Type> = .none
    var uniqueESSymbolTypes: Map<Symbol, Type> = .none
    var thisExpandoKinds: Map<Symbol, ThisAssignmentDeclarationKind> = .none
    var thisExpandoLocations: Map<Symbol, Node> = .none
    var subtypeReductionCache: Map<TypeKey, Slice<Type>> = .none
    var cachedTypes: Map<CachedTypeKey, Type> = .none
    var cachedSignatures: Map<CachedSignatureKey, Signature> = .none
    var undefinedProperties: Map<Symbol, Symbol> = .none
    var narrowedTypes: Map<NarrowedTypeKey, Type> = .none
    var assignmentReducedTypes: Map<AssignmentReducedKey, Type> = .none
    var discriminatedContextualTypes: Map<DiscriminatedContextualTypeKey, Type> = .none
    var instantiationExpressionTypes: Map<InstantiationExpressionKey, Type> = .none
    var substitutionTypes: Map<SubstitutionTypeKey, Type> = .none
    var reverseMappedCache: Map<ReverseMappedTypeKey, Type> = .none
    var reverseHomomorphicMappedCache: Map<ReverseMappedTypeKey, Type> = .none
    var iterationTypesCache: Table<IterationTypesKey, IterationTypes> = .none
    var memberLayoutCache: Map<TypeKey, MemberLayout> = .none
    var markerTypes: HandleSet<Type> = .none
    var resolvingExplicitTypeOfSymbol: HandleSet<Symbol> = .none
    var constructorOrFunctionChecked: HandleSet<Symbol> = .none
    var undefinedSymbol: Symbol = .none
    var argumentsSymbol: Symbol = .none
    var requireSymbol: Symbol = .none
    var unknownSymbol: Symbol = .none
    var unresolvedSymbols: Map<Text, Symbol> = .none
    var errorTypes: Map<TypeKey, Type> = .none
    var moduleSymbols: Map<Node, Symbol> = .none
    var globalThisSymbol: Symbol = .none
    var symbolTableAliasCache: Map<Int, Slice<Symbol>> = .none
    var classExpressionNameTables: Map<Int, SymbolTable> = .none
    var resolveName: ((Node, Text, SymbolFlags, Message?, Bool, Bool) -> Symbol)!
    var resolveNameForSymbolSuggestion: ((Node, Text, SymbolFlags, Message?, Bool, Bool) -> Symbol)!
    var tupleTypes: Map<TypeKey, Type> = .none
    var unionTypes: Map<TypeKey, Type> = .none
    var unionOfUnionTypes: Map<UnionOfUnionKey, Type> = .none
    var intersectionTypes: Map<TypeKey, Type> = .none
    var propertiesTypes: Map<PropertiesTypesKey, Type> = .none
    var diagnostics: DiagnosticsCollection = DiagnosticsCollection()
    var suggestionDiagnostics: DiagnosticsCollection = DiagnosticsCollection()
    var layoutMembers: SymbolTable = .none
    var layoutBaseIndices: Slice<Int> = .none
    var freeTypeSets: TemporaryTypeSet!
    var freePropertyCounts: TemporaryPropertyCounts = .none
    var mergedExportsChecked: HandleSet<Symbol> = .none
    var regExpScanner: Scanner!
    var patternForType: Map<Type, Node> = .none
    var contextFreeTypes: Map<Node, Type> = .none
    var anyType: Type = .none
    var autoType: Type = .none
    var wildcardType: Type = .none
    var blockedStringType: Type = .none
    var errorType: Type = .none
    var unresolvedType: Type = .none
    var nonInferrableAnyType: Type = .none
    var intrinsicMarkerType: Type = .none
    var unknownType: Type = .none
    var undefinedType: Type = .none
    var undefinedWideningType: Type = .none
    var missingType: Type = .none
    var undefinedOrMissingType: Type = .none
    var optionalType: Type = .none
    var nullType: Type = .none
    var nullWideningType: Type = .none
    var stringType: Type = .none
    var numberType: Type = .none
    var bigintType: Type = .none
    var regularFalseType: Type = .none
    var falseType: Type = .none
    var regularTrueType: Type = .none
    var trueType: Type = .none
    var booleanType: Type = .none
    var esSymbolType: Type = .none
    var voidType: Type = .none
    var neverType: Type = .none
    var silentNeverType: Type = .none
    var implicitNeverType: Type = .none
    var unreachableNeverType: Type = .none
    var nonPrimitiveType: Type = .none
    var stringOrNumberType: Type = .none
    var stringNumberSymbolType: Type = .none
    var numberOrBigIntType: Type = .none
    var templateConstraintType: Type = .none
    var numericStringType: Type = .none
    var uniqueLiteralType: Type = .none
    var uniqueLiteralMapper: Mapper = .none
    var reliabilityFlags: RelationComparisonResult = .none
    var reportUnreliableMapper: Mapper = .none
    var reportUnmeasurableMapper: Mapper = .none
    var restrictiveMapper: Mapper = .none
    var permissiveMapper: Mapper = .none
    var emptyObjectType: Type = .none
    var emptyJsxObjectType: Type = .none
    var emptyFreshJsxObjectType: Type = .none
    var emptyTypeLiteralType: Type = .none
    var unknownEmptyObjectType: Type = .none
    var unknownUnionType: Type = .none
    var emptyGenericType: Type = .none
    var anyFunctionType: Type = .none
    var noConstraintType: Type = .none
    var circularConstraintType: Type = .none
    var resolvingDefaultType: Type = .none
    var markerSuperType: Type = .none
    var markerSubType: Type = .none
    var markerOtherType: Type = .none
    var markerSuperTypeForCheck: Type = .none
    var markerSubTypeForCheck: Type = .none
    var noTypePredicate: TypePredicate = .none
    var anySignature: Signature = .none
    var unknownSignature: Signature = .none
    var resolvingSignature: Signature = .none
    var silentNeverSignature: Signature = .none
    var cachedArgumentsReferenced: Map<Node, Bool> = .none
    var enumNumberIndexInfo: IndexInfo = .none
    var anyBaseTypeIndexInfo: IndexInfo = .none
    var patternAmbientModules: Slice<PatternAmbientModule> = .none
    var patternAmbientModuleAugmentations: SymbolTable = .none
    var patternAmbientModuleAugmentationTargets: SymbolTable = .none
    var moduleImportAttributesTypes: Map<Symbol, Type> = .none
    var globalObjectType: Type = .none
    var globalFunctionType: Type = .none
    var globalCallableFunctionType: Type = .none
    var globalNewableFunctionType: Type = .none
    var globalArrayType: Type = .none
    var globalReadonlyArrayType: Type = .none
    var globalStringType: Type = .none
    var globalNumberType: Type = .none
    var globalBooleanType: Type = .none
    var globalRegExpType: Type = .none
    var globalThisType: Type = .none
    var anyArrayType: Type = .none
    var autoArrayType: Type = .none
    var anyReadonlyArrayType: Type = .none
    var deferredGlobalImportMetaExpressionType: Type = .none
    var contextualBindingPatterns: Slice<Node> = .none
    var emptyStringType: Type = .none
    var zeroType: Type = .none
    var zeroBigIntType: Type = .none
    var typeofType: Type = .none
    var typeResolutions: [TypeResolution] = .none
    var resolutionStart: Int = 0
    var varianceStack: [VarianceStackEntry] = .none
    var callResolutionStack: Slice<Node> = .none
    var apparentArgumentCount: Out<Int>!
    var lastGetCombinedNodeFlagsNode: Node = .none
    var lastGetCombinedNodeFlagsResult: NodeFlags = .none
    var lastGetCombinedModifierFlagsNode: Node = .none
    var lastGetCombinedModifierFlagsResult: ModifierFlags = .none
    var freeinferenceState: InferenceState = .none
    var freeFlowState: FlowState!
    var flowLoopCache: Map<FlowLoopKey, Type> = .none
    var flowLoopStack: [FlowLoopInfo] = .none
    var sharedFlows: [SharedFlow] = .none
    var antecedentTypes: Slice<Type> = .none
    var flowAnalysisDisabled: Bool = false
    var flowInvocationCount: Int = 0
    var flowTypeCache: Map<Node, Type> = .none
    var lastFlowNode: FlowNode = .none
    var lastFlowNodeReachable: Bool = false
    var flowNodeReachable: Map<FlowNode, Bool> = .none
    var flowNodePostSuper: Map<FlowNode, Bool> = .none
    var renamedBindingElementsInTypes: Slice<Node> = .none
    var contextualInfos: [ContextualInfo] = .none
    var inferenceContextInfos: [InferenceContextInfo] = .none
    var awaitedTypeStack: Slice<Type> = .none
    var reverseMappedSourceStack: Slice<Type> = .none
    var reverseMappedTargetStack: Slice<Type> = .none
    var resolvingObjectTypeStack: [ResolvingObjectType] = .none
    var reverseExpandingFlags: ExpandingFlags = .none
    var freeRelater: Relater!
    var subtypeRelation: Relation!
    var strictSubtypeRelation: Relation!
    var assignableRelation: Relation!
    var comparableRelation: Relation!
    var identityRelation: Relation!
    var enumRelation: Map<EnumRelationKey, RelationComparisonResult> = .none
    var getGlobalESSymbolType: (() -> Type)!
    var getGlobalBigIntType: (() -> Type)!
    var getGlobalImportMetaType: (() -> Type)!
    var getGlobalImportAttributesType: (() -> Type)!
    var getGlobalImportAttributesTypeChecked: (() -> Type)!
    var getGlobalNonNullableTypeAliasOrNil: (() -> Symbol)!
    var getGlobalExtractSymbol: (() -> Symbol)!
    var getGlobalDisposableType: (() -> Type)!
    var getGlobalAsyncDisposableType: (() -> Type)!
    var getGlobalAwaitedSymbol: (() -> Symbol)!
    var getGlobalAwaitedSymbolOrNil: (() -> Symbol)!
    var getGlobalNaNSymbolOrNil: (() -> Symbol)!
    var getGlobalRecordSymbol: (() -> Symbol)!
    var getGlobalTemplateStringsArrayType: (() -> Type)!
    var getGlobalESSymbolConstructorSymbolOrNil: (() -> Symbol)!
    var getGlobalESSymbolConstructorTypeSymbolOrNil: (() -> Symbol)!
    var getGlobalImportCallOptionsType: (() -> Type)!
    var getGlobalImportCallOptionsTypeChecked: (() -> Type)!
    var getGlobalPromiseType: (() -> Type)!
    var getGlobalPromiseTypeChecked: (() -> Type)!
    var getGlobalPromiseLikeType: (() -> Type)!
    var getGlobalAbstractModuleSourceType: (() -> Type)!
    var getGlobalPromiseConstructorSymbol: (() -> Symbol)!
    var getGlobalPromiseConstructorSymbolOrNil: (() -> Symbol)!
    var getGlobalOmitSymbol: (() -> Symbol)!
    var getGlobalNoInferSymbolOrNil: (() -> Symbol)!
    var getGlobalIteratorType: (() -> Type)!
    var getGlobalIterableType: (() -> Type)!
    var getGlobalIterableTypeChecked: (() -> Type)!
    var getGlobalIterableIteratorType: (() -> Type)!
    var getGlobalIterableIteratorTypeChecked: (() -> Type)!
    var getGlobalIteratorObjectType: (() -> Type)!
    var getGlobalGeneratorType: (() -> Type)!
    var getGlobalAsyncIteratorType: (() -> Type)!
    var getGlobalAsyncIterableType: (() -> Type)!
    var getGlobalAsyncIterableTypeChecked: (() -> Type)!
    var getGlobalAsyncIterableIteratorType: (() -> Type)!
    var getGlobalAsyncIterableIteratorTypeChecked: (() -> Type)!
    var getGlobalAsyncIteratorObjectType: (() -> Type)!
    var getGlobalAsyncGeneratorType: (() -> Type)!
    var getGlobalIteratorYieldResultType: (() -> Type)!
    var getGlobalIteratorReturnResultType: (() -> Type)!
    var getGlobalTypedPropertyDescriptorType: (() -> Type)!
    var getGlobalClassDecoratorContextType: (() -> Type)!
    var getGlobalClassMethodDecoratorContextType: (() -> Type)!
    var getGlobalClassGetterDecoratorContextType: (() -> Type)!
    var getGlobalClassSetterDecoratorContextType: (() -> Type)!
    var getGlobalClassAccessorDecoratorContxtType: (() -> Type)!
    var getGlobalClassAccessorDecoratorContextType: (() -> Type)!
    var getGlobalClassAccessorDecoratorTargetType: (() -> Type)!
    var getGlobalClassAccessorDecoratorResultType: (() -> Type)!
    var getGlobalClassFieldDecoratorContextType: (() -> Type)!
    var syncIterationTypesResolver: IterationTypesResolver!
    var asyncIterationTypesResolver: IterationTypesResolver!
    var isPrimitiveOrObjectOrEmptyType: ((Type) -> Bool)!
    var couldContainTypeVariables: ((Type) -> Bool)!
    var isStringIndexSignatureOnlyType: ((Type) -> Bool)!
    var markNodeAssignments: ((Node) -> Bool)!
    var compareTypesAssignable: ((Type, Type, Bool) -> Ternary)!
    var _jsxNamespace: Text = .none
    var _jsxFactoryEntity: Node = .none
    var skipDirectInferenceNodes: HandleSet<Node> = .none
    var packagesMap: Map<Text, Bool> = .none
    var activeMappers: Slice<Mapper> = .none
    var activeTypeMappersCaches: Slice<Map<TypeKey, Type>> = .none
    /// Empty ones to use again.
    var spareTypeMapperCaches: Slice<Map<TypeKey, Type>> = .none
    var ambientModules: Slice<Symbol> = .none
    var withinUnreachableCode: Bool = false
    var reportedUnreachableNodes: HandleSet<Node> = .none
    var nonExistentProperties: HandleSet<NonExistentPropertyKey> = .none
    var deferredDiagnosticCallbacks: [() -> Void] = .none
}
