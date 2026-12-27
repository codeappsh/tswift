nonisolated(unsafe) let getFeatureMap: () -> Map<Text, Slice<FeatureMapEntry>> = once({ Map<Text, Slice<FeatureMapEntry>>([(Text("Array"), Slice<FeatureMapEntry>([FeatureMapEntry.make(lib: Text("es2015"), props: Slice<Text>([Text("find"), Text("findIndex"), Text("fill"), Text("copyWithin"), Text("entries"), Text("keys"), Text("values")])), FeatureMapEntry.make(lib: Text("es2016"), props: .of(Text("includes"))), FeatureMapEntry.make(lib: Text("es2019"), props: .of(Text("flat"), Text("flatMap"))), FeatureMapEntry.make(lib: Text("es2022"), props: .of(Text("at"))), FeatureMapEntry.make(lib: Text("es2023"), props: Slice<Text>([Text("findLastIndex"), Text("findLast"), Text("toReversed"), Text("toSorted"), Text("toSpliced"), Text("with")]))])), (Text("Iterator"), .of(FeatureMapEntry.make(lib: Text("es2015"), props: Slice<Text>.empty))), (Text("IteratorConstructor"), .of(FeatureMapEntry.make(lib: Text("es2026"), props: .of(Text("concat"))))), (Text("RawJSON"), .of(FeatureMapEntry.make(lib: Text("es2026"), props: Slice<Text>.empty))), (Text("JSON"), .of(FeatureMapEntry.make(lib: Text("es2026"), props: .of(Text("isRawJSON"), Text("rawJSON"))))), (Text("AsyncIterator"), .of(FeatureMapEntry.make(lib: Text("es2015"), props: Slice<Text>.empty))), (Text("ArrayBuffer"), .of(FeatureMapEntry.make(lib: Text("es2024"), props: Slice<Text>([Text("maxByteLength"), Text("resizable"), Text("resize"), Text("detached"), Text("transfer"), Text("transferToFixedLength")])))), (Text("Atomics"), .of(FeatureMapEntry.make(lib: Text("es2017"), props: Slice<Text>([Text("add"), Text("and"), Text("compareExchange"), Text("exchange"), Text("isLockFree"), Text("load"), Text("or"), Text("store"), Text("sub"), Text("wait"), Text("notify"), Text("xor")])), FeatureMapEntry.make(lib: Text("es2024"), props: .of(Text("waitAsync"))))), (Text("SharedArrayBuffer"), .of(FeatureMapEntry.make(lib: Text("es2017"), props: .of(Text("byteLength"), Text("slice"))), FeatureMapEntry.make(lib: Text("es2024"), props: .of(Text("growable"), Text("maxByteLength"), Text("grow"))))), (Text("AsyncIterable"), .of(FeatureMapEntry.make(lib: Text("es2018"), props: Slice<Text>.empty))), (Text("AsyncIterableIterator"), .of(FeatureMapEntry.make(lib: Text("es2018"), props: Slice<Text>.empty))), (Text("AsyncGenerator"), .of(FeatureMapEntry.make(lib: Text("es2018"), props: Slice<Text>.empty))), (Text("AsyncGeneratorFunction"), .of(FeatureMapEntry.make(lib: Text("es2018"), props: Slice<Text>.empty))), (Text("RegExp"), .of(FeatureMapEntry.make(lib: Text("es2015"), props: .of(Text("flags"), Text("sticky"), Text("unicode"))), FeatureMapEntry.make(lib: Text("es2018"), props: .of(Text("dotAll"))), FeatureMapEntry.make(lib: Text("es2024"), props: .of(Text("unicodeSets"))))), (Text("RegExpConstructor"), .of(FeatureMapEntry.make(lib: Text("es2025"), props: .of(Text("escape"))))), (Text("Reflect"), .of(FeatureMapEntry.make(lib: Text("es2015"), props: Slice<Text>([Text("apply"), Text("construct"), Text("defineProperty"), Text("deleteProperty"), Text("get"), Text("getOwnPropertyDescriptor"), Text("getPrototypeOf"), Text("has"), Text("isExtensible"), Text("ownKeys"), Text("preventExtensions"), Text("set"), Text("setPrototypeOf")])))), (Text("ArrayConstructor"), .of(FeatureMapEntry.make(lib: Text("es2015"), props: .of(Text("from"), Text("of"))), FeatureMapEntry.make(lib: Text("es2026"), props: .of(Text("fromAsync"))))), (Text("ObjectConstructor"), Slice<FeatureMapEntry>([FeatureMapEntry.make(lib: Text("es2015"), props: Slice<Text>([Text("assign"), Text("getOwnPropertySymbols"), Text("keys"), Text("is"), Text("setPrototypeOf")])), FeatureMapEntry.make(lib: Text("es2017"), props: .of(Text("values"), Text("entries"), Text("getOwnPropertyDescriptors"))), FeatureMapEntry.make(lib: Text("es2019"), props: .of(Text("fromEntries"))), FeatureMapEntry.make(lib: Text("es2022"), props: .of(Text("hasOwn"))), FeatureMapEntry.make(lib: Text("es2024"), props: .of(Text("groupBy")))])), (Text("NumberConstructor"), .of(FeatureMapEntry.make(lib: Text("es2015"), props: Slice<Text>([Text("isFinite"), Text("isInteger"), Text("isNaN"), Text("isSafeInteger"), Text("parseFloat"), Text("parseInt")])))), (Text("Math"), .of(FeatureMapEntry.make(lib: Text("es2015"), props: Slice<Text>([Text("clz32"), Text("imul"), Text("sign"), Text("log10"), Text("log2"), Text("log1p"), Text("expm1"), Text("cosh"), Text("sinh"), Text("tanh"), Text("acosh"), Text("asinh"), Text("atanh"), Text("hypot"), Text("trunc"), Text("fround"), Text("cbrt")])), FeatureMapEntry.make(lib: Text("es2025"), props: .of(Text("f16round"))), FeatureMapEntry.make(lib: Text("es2026"), props: .of(Text("sumPrecise"))))), (Text("Map"), .of(FeatureMapEntry.make(lib: Text("es2015"), props: .of(Text("entries"), Text("keys"), Text("values"))), FeatureMapEntry.make(lib: Text("es2026"), props: .of(Text("getOrInsert"), Text("getOrInsertComputed"))))), (Text("MapConstructor"), .of(FeatureMapEntry.make(lib: Text("es2024"), props: .of(Text("groupBy"))))), (Text("Set"), .of(FeatureMapEntry.make(lib: Text("es2015"), props: .of(Text("entries"), Text("keys"), Text("values"))), FeatureMapEntry.make(lib: Text("es2025"), props: Slice<Text>([Text("union"), Text("intersection"), Text("difference"), Text("symmetricDifference"), Text("isSubsetOf"), Text("isSupersetOf"), Text("isDisjointFrom")])))), (Text("PromiseConstructor"), Slice<FeatureMapEntry>([FeatureMapEntry.make(lib: Text("es2015"), props: .of(Text("all"), Text("race"), Text("reject"), Text("resolve"))), FeatureMapEntry.make(lib: Text("es2020"), props: .of(Text("allSettled"))), FeatureMapEntry.make(lib: Text("es2021"), props: .of(Text("any"))), FeatureMapEntry.make(lib: Text("es2024"), props: .of(Text("withResolvers"))), FeatureMapEntry.make(lib: Text("es2025"), props: .of(Text("try")))])), (Text("Symbol"), .of(FeatureMapEntry.make(lib: Text("es2015"), props: .of(Text("for"), Text("keyFor"))), FeatureMapEntry.make(lib: Text("es2019"), props: .of(Text("description"))))), (Text("WeakMap"), .of(FeatureMapEntry.make(lib: Text("es2015"), props: Slice<Text>.empty), FeatureMapEntry.make(lib: Text("es2026"), props: .of(Text("getOrInsert"), Text("getOrInsertComputed"))))), (Text("WeakSet"), .of(FeatureMapEntry.make(lib: Text("es2015"), props: Slice<Text>.empty))), (Text("String"), Slice<FeatureMapEntry>([FeatureMapEntry.make(lib: Text("es2015"), props: Slice<Text>([Text("codePointAt"), Text("includes"), Text("endsWith"), Text("normalize"), Text("repeat"), Text("startsWith"), Text("anchor"), Text("big"), Text("blink"), Text("bold"), Text("fixed"), Text("fontcolor"), Text("fontsize"), Text("italics"), Text("link"), Text("small"), Text("strike"), Text("sub"), Text("sup")])), FeatureMapEntry.make(lib: Text("es2017"), props: .of(Text("padStart"), Text("padEnd"))), FeatureMapEntry.make(lib: Text("es2019"), props: .of(Text("trimStart"), Text("trimEnd"), Text("trimLeft"), Text("trimRight"))), FeatureMapEntry.make(lib: Text("es2020"), props: .of(Text("matchAll"))), FeatureMapEntry.make(lib: Text("es2021"), props: .of(Text("replaceAll"))), FeatureMapEntry.make(lib: Text("es2022"), props: .of(Text("at"))), FeatureMapEntry.make(lib: Text("es2024"), props: .of(Text("isWellFormed"), Text("toWellFormed")))])), (Text("StringConstructor"), .of(FeatureMapEntry.make(lib: Text("es2015"), props: .of(Text("fromCodePoint"), Text("raw"))))), (Text("DateTimeFormat"), .of(FeatureMapEntry.make(lib: Text("es2017"), props: .of(Text("formatToParts"))))), (Text("Promise"), .of(FeatureMapEntry.make(lib: Text("es2015"), props: Slice<Text>.empty), FeatureMapEntry.make(lib: Text("es2018"), props: .of(Text("finally"))))), (Text("RegExpMatchArray"), .of(FeatureMapEntry.make(lib: Text("es2018"), props: .of(Text("groups"))))), (Text("RegExpExecArray"), .of(FeatureMapEntry.make(lib: Text("es2018"), props: .of(Text("groups"))))), (Text("Intl"), Slice<FeatureMapEntry>([FeatureMapEntry.make(lib: Text("es2018"), props: .of(Text("PluralRules"))), FeatureMapEntry.make(lib: Text("es2020"), props: .of(Text("RelativeTimeFormat"), Text("Locale"), Text("DisplayNames"))), FeatureMapEntry.make(lib: Text("es2021"), props: .of(Text("ListFormat"), Text("DateTimeFormat"))), FeatureMapEntry.make(lib: Text("es2022"), props: .of(Text("Segmenter"))), FeatureMapEntry.make(lib: Text("es2025"), props: .of(Text("DurationFormat")))])), (Text("NumberFormat"), .of(FeatureMapEntry.make(lib: Text("es2018"), props: .of(Text("formatToParts"))))), (Text("SymbolConstructor"), .of(FeatureMapEntry.make(lib: Text("es2020"), props: .of(Text("matchAll"))), FeatureMapEntry.make(lib: Text("esnext"), props: .of(Text("metadata"), Text("dispose"), Text("asyncDispose"))))), (Text("DataView"), .of(FeatureMapEntry.make(lib: Text("es2020"), props: .of(Text("setBigInt64"), Text("setBigUint64"), Text("getBigInt64"), Text("getBigUint64"))), FeatureMapEntry.make(lib: Text("es2025"), props: .of(Text("setFloat16"), Text("getFloat16"))))), (Text("BigInt"), .of(FeatureMapEntry.make(lib: Text("es2020"), props: Slice<Text>.empty))), (Text("RelativeTimeFormat"), .of(FeatureMapEntry.make(lib: Text("es2020"), props: .of(Text("format"), Text("formatToParts"), Text("resolvedOptions"))))), (Text("Int8Array"), .of(FeatureMapEntry.make(lib: Text("es2022"), props: .of(Text("at"))), FeatureMapEntry.make(lib: Text("es2023"), props: Slice<Text>([Text("findLastIndex"), Text("findLast"), Text("toReversed"), Text("toSorted"), Text("toSpliced"), Text("with")])))), (Text("Uint8Array"), .of(FeatureMapEntry.make(lib: Text("es2022"), props: .of(Text("at"))), FeatureMapEntry.make(lib: Text("es2023"), props: Slice<Text>([Text("findLastIndex"), Text("findLast"), Text("toReversed"), Text("toSorted"), Text("toSpliced"), Text("with")])), FeatureMapEntry.make(lib: Text("es2026"), props: .of(Text("toBase64"), Text("setFromBase64"), Text("toHex"), Text("setFromHex"))))), (Text("Uint8ClampedArray"), .of(FeatureMapEntry.make(lib: Text("es2022"), props: .of(Text("at"))), FeatureMapEntry.make(lib: Text("es2023"), props: Slice<Text>([Text("findLastIndex"), Text("findLast"), Text("toReversed"), Text("toSorted"), Text("toSpliced"), Text("with")])))), (Text("Int16Array"), .of(FeatureMapEntry.make(lib: Text("es2022"), props: .of(Text("at"))), FeatureMapEntry.make(lib: Text("es2023"), props: Slice<Text>([Text("findLastIndex"), Text("findLast"), Text("toReversed"), Text("toSorted"), Text("toSpliced"), Text("with")])))), (Text("Uint16Array"), .of(FeatureMapEntry.make(lib: Text("es2022"), props: .of(Text("at"))), FeatureMapEntry.make(lib: Text("es2023"), props: Slice<Text>([Text("findLastIndex"), Text("findLast"), Text("toReversed"), Text("toSorted"), Text("toSpliced"), Text("with")])))), (Text("Int32Array"), .of(FeatureMapEntry.make(lib: Text("es2022"), props: .of(Text("at"))), FeatureMapEntry.make(lib: Text("es2023"), props: Slice<Text>([Text("findLastIndex"), Text("findLast"), Text("toReversed"), Text("toSorted"), Text("toSpliced"), Text("with")])))), (Text("Uint32Array"), .of(FeatureMapEntry.make(lib: Text("es2022"), props: .of(Text("at"))), FeatureMapEntry.make(lib: Text("es2023"), props: Slice<Text>([Text("findLastIndex"), Text("findLast"), Text("toReversed"), Text("toSorted"), Text("toSpliced"), Text("with")])))), (Text("Float16Array"), .of(FeatureMapEntry.make(lib: Text("es2025"), props: Slice<Text>.empty))), (Text("Float32Array"), .of(FeatureMapEntry.make(lib: Text("es2022"), props: .of(Text("at"))), FeatureMapEntry.make(lib: Text("es2023"), props: Slice<Text>([Text("findLastIndex"), Text("findLast"), Text("toReversed"), Text("toSorted"), Text("toSpliced"), Text("with")])))), (Text("Float64Array"), .of(FeatureMapEntry.make(lib: Text("es2022"), props: .of(Text("at"))), FeatureMapEntry.make(lib: Text("es2023"), props: Slice<Text>([Text("findLastIndex"), Text("findLast"), Text("toReversed"), Text("toSorted"), Text("toSpliced"), Text("with")])))), (Text("BigInt64Array"), .of(FeatureMapEntry.make(lib: Text("es2020"), props: Slice<Text>.empty), FeatureMapEntry.make(lib: Text("es2022"), props: .of(Text("at"))), FeatureMapEntry.make(lib: Text("es2023"), props: Slice<Text>([Text("findLastIndex"), Text("findLast"), Text("toReversed"), Text("toSorted"), Text("toSpliced"), Text("with")])))), (Text("BigUint64Array"), .of(FeatureMapEntry.make(lib: Text("es2020"), props: Slice<Text>.empty), FeatureMapEntry.make(lib: Text("es2022"), props: .of(Text("at"))), FeatureMapEntry.make(lib: Text("es2023"), props: Slice<Text>([Text("findLastIndex"), Text("findLast"), Text("toReversed"), Text("toSorted"), Text("toSpliced"), Text("with")])))), (Text("Error"), .of(FeatureMapEntry.make(lib: Text("es2022"), props: .of(Text("cause"))))), (Text("ErrorConstructor"), .of(FeatureMapEntry.make(lib: Text("es2026"), props: .of(Text("isError"))))), (Text("Uint8ArrayConstructor"), .of(FeatureMapEntry.make(lib: Text("es2026"), props: .of(Text("fromBase64"), Text("fromHex"))))), (Text("DisposableStack"), .of(FeatureMapEntry.make(lib: Text("esnext"), props: Slice<Text>.empty))), (Text("AsyncDisposableStack"), .of(FeatureMapEntry.make(lib: Text("esnext"), props: Slice<Text>.empty))), (Text("Date"), .of(FeatureMapEntry.make(lib: Text("esnext"), props: .of(Text("toTemporalInstant")))))]) })
func newDiagnosticForNode(_ node: Node, _ message: Message!, _ args: [LiteralValue] = []) -> Diagnostic! {
    var file: SourceFileNode = .none
    var loc: TextRange = .none
    if node.exists {
        file = node.sourceFile
        loc = getErrorRangeForNode(file, node)
    }
    return newDiagnostic(file, loc, message, args)
}

func newDiagnosticChainForNode(_ chain: Diagnostic!, _ node: Node, _ message: Message!, _ args: [LiteralValue] = []) -> Diagnostic! {
    if chain != nil {
        return newDiagnosticChain(chain, message, args)
    }
    return newDiagnosticForNode(node, message, args)
}

func findInMap<K: Handle & MapKey, V: Handle & MapKey>(_ m: Map<K, V>, _ predicate: (V) -> Bool) -> V {
    for (_, value) in m {
        if predicate(value) {
            return value
        }
    }
    return V().value
}

func tokenIsIdentifierOrKeyword(_ token: Kind) -> Bool {
    return token >= .identifier
}

func tokenIsIdentifierOrKeywordOrGreaterThan(_ token: Kind) -> Bool {
    return token == .greaterThanToken || tokenIsIdentifierOrKeyword(token)
}

func hasOverrideModifier(_ node: Node) -> Bool {
    return hasSyntacticModifier(node, .override)
}

func hasAsyncModifier(_ node: Node) -> Bool {
    return hasSyntacticModifier(node, .async)
}

func getSelectedModifierFlags(_ node: Node, _ flags: ModifierFlags) -> ModifierFlags {
    return node.modifierFlags & flags
}

func hasReadonlyModifier(_ node: Node) -> Bool {
    return hasModifier(node, .readonly)
}

func isStaticPrivateIdentifierProperty(_ s: Symbol) -> Bool {
    return s.valueDeclaration.exists && isPrivateIdentifierClassElementDeclaration(s.valueDeclaration) && isStatic(s.valueDeclaration)
}

func isEmptyObjectLiteral(_ expression: Node) -> Bool {
    return expression.kind == .objectLiteralExpression && expression.properties.nodes.isEmpty
}

func getAssignmentTargetKind(_ node: Node) -> AssignmentKind {
    let target = getAssignmentTarget(node)
    if target.isNone {
        return .none
    }
    switch target.kind {
    case .binaryExpression:
        let binaryOperator = target.asBinaryExpression.operatorToken.kind
        if binaryOperator == .equalsToken || binaryOperator.isLogicalAssignment {
            return .definite
        }
        return .compound
    case .prefixUnaryExpression, .postfixUnaryExpression:
        return .compound
    case .forInStatement, .forOfStatement:
        return .definite
    default:
        break
    }
    fatalError("Unhandled case in getAssignmentTargetKind")
}

func isDeleteTarget(_ node: Node) -> Bool {
    var node = node
    if !isAccessExpression(node) {
        return false
    }
    node = walkUpParenthesizedExpressions(node.parent)
    return node.exists && node.kind == .deleteExpression
}

func isInCompoundLikeAssignment(_ node: Node) -> Bool {
    let target = getAssignmentTarget(node)
    return target.exists && isAssignmentExpression(target, true) && isCompoundLikeAssignment(target)
}

func isCompoundLikeAssignment(_ assignment: Node) -> Bool {
    let right = assignment.asBinaryExpression.right.skippingParentheses
    return right.kind == .binaryExpression && isShiftOperatorOrHigher(right.asBinaryExpression.operatorToken.kind)
}

func isConstTypeReference(_ node: Node) -> Bool {
    return node.kind == .typeReference && node.typeArguments.nodes.isEmpty && node.asTypeReferenceNode.typeName.kind == .identifier && node.asTypeReferenceNode.typeName.text == "const"
}

// isConstTypeReferenceName reports whether node is the `const` type name of a `const`
// assertion (`x as const` / `<const>x`), which must not be resolved as a real name.
func isConstTypeReferenceName(_ node: Node) -> Bool {
    return node.exists && node.kind == .identifier && node.parent.exists && isConstTypeReference(node.parent) && node.parent.parent.exists && isAssertionExpression(node.parent.parent)
}

// isExportAssignmentExpressionName reports whether node is (the root entity name of) the
// expression of an `export =` / `export default` assignment. Referencing a namespace or
// type-only name there is legal, and checkExportAssignment decides whether it is an error,
// so checkIdentifier must not report a value-usage error for it.
func isExportAssignmentExpressionName(_ node: Node) -> Bool {
    if node.isNone {
        return false
    }
    var current = node
    while current.parent.exists && isPropertyAccessOrQualifiedName(current.parent) {
        current = current.parent
    }
    return current.parent.exists && current.parent.kind == .exportAssignment && current.parent.expression == current
}

func getSingleVariableOfVariableStatement(_ node: Node) -> Node {
    if !(node.kind == .variableStatement) {
        return .none
    }
    return node.asVariableStatement.declarationList.asVariableDeclarationList.declarations.nodes.first
}

func isTypeReferenceIdentifier(_ node: Node) -> Bool {
    var node = node
    while node.parent.kind == .qualifiedName {
        node = node.parent
    }
    return node.parent.kind == .typeReference
}

func isInTypeQuery(_ node: Node) -> Bool {
    // TypeScript 1.0 spec (April 2014): 3.6.3
    // A type query consists of the keyword typeof followed by an expression.
    // The expression is restricted to a single identifier or a sequence of identifiers separated by periods
    return findAncestorOrQuit(node, { (n: Node) -> FindAncestorResult in
        switch n.kind {
        case .typeQuery:
            return .true
        case .identifier, .qualifiedName:
            return .false
        default:
            break
        }
        return .quit
    }).exists
}

func canHaveLocals(_ node: Node) -> Bool {
    switch node.kind {
    case .arrowFunction, .block, .callSignature, .caseBlock, .catchClause, .classStaticBlockDeclaration, .conditionalType, .constructor, .constructorType, .constructSignature, .forStatement, .forInStatement, .forOfStatement, .functionDeclaration, .functionExpression, .functionType, .getAccessor, .indexSignature, .jsDocSignature, .mappedType, .methodDeclaration, .methodSignature, .moduleDeclaration, .setAccessor, .sourceFile, .typeAliasDeclaration, .jsTypeAliasDeclaration:
        return true
    default:
        break
    }
    return false
}

func isShorthandAmbientModuleSymbol(_ moduleSymbol: Symbol) -> Bool {
    return isShorthandAmbientModule(moduleSymbol.valueDeclaration)
}

func isShorthandAmbientModule(_ node: Node) -> Bool {
    // The only kind of module that can be missing a body is a shorthand ambient module.
    return node.exists && node.kind == .moduleDeclaration && node.body.isNone
}

func getAliasDeclarationFromName(_ node: Node) -> Node {
    switch node.parent.kind {
    case .importClause, .importSpecifier, .namespaceImport, .exportSpecifier, .exportAssignment, .importEqualsDeclaration, .namespaceExport:
        return node.parent
    case .qualifiedName:
        return getAliasDeclarationFromName(node.parent)
    default:
        break
    }
    return .none
}

func entityNameToString(_ name: Node) -> Text {
    return entityNameToString(name, getTextOfNode)
}

func getContainingQualifiedNameNode(_ node: Node) -> Node {
    var node = node
    while node.parent.kind == .qualifiedName {
        node = node.parent
    }
    return node
}

func isSideEffectImport(_ node: Node) -> Bool {
    let ancestor = findAncestor(node, { $0.kind == .importDeclaration })
    return ancestor.exists && ancestor.importClause.isNone
}

func getExternalModuleRequireArgument(_ node: Node) -> Node {
    if isVariableDeclarationInitializedToRequire(node) {
        return node.initializer.arguments.nodes[0]
    }
    return .none
}

func isRightSideOfAccessExpression(_ node: Node) -> Bool {
    return node.parent.exists && (node.parent.kind == .propertyAccessExpression && node.parent.name == node || node.parent.kind == .elementAccessExpression && node.parent.asElementAccessExpression.argumentExpression == node)
}

func isTopLevelInExternalModuleAugmentation(_ node: Node) -> Bool {
    return node.exists && node.parent.exists && node.parent.kind == .moduleBlock && isExternalModuleAugmentation(node.parent.parent)
}

func isSyntacticDefault(_ node: Node) -> Bool {
    return (node.kind == .exportAssignment && !node.asExportAssignment.isExportEquals) || hasSyntacticModifier(node, .default) || node.kind == .exportSpecifier || node.kind == .namespaceExport
}

func hasExportAssignmentSymbol(_ moduleSymbol: Symbol) -> Bool {
    return moduleSymbol.exports[SymbolName.exportEquals].exists
}

func isTypeAlias(_ node: Node) -> Bool {
    return isTypeOrJSTypeAliasDeclaration(node)
}

func hasOnlyExpressionInitializer(_ node: Node) -> Bool {
    switch node.kind {
    case .variableDeclaration, .parameter, .bindingElement, .propertyDeclaration, .propertyAssignment, .enumMember:
        return true
    default:
        break
    }
    return false
}

func hasDotDotDotToken(_ node: Node) -> Bool {
    switch node.kind {
    case .parameter:
        return node.asParameterDeclaration.dotDotDotToken.exists
    case .bindingElement:
        return node.asBindingElement.dotDotDotToken.exists
    case .namedTupleMember:
        return node.asNamedTupleMember.dotDotDotToken.exists
    case .jsxExpression:
        return node.asJsxExpression.dotDotDotToken.exists
    default:
        break
    }
    return false
}

func isTypeAny(_ t: Type) -> Bool {
    return t.exists && t.flags.has(.any)
}

func isJSDocOptionalParameter(_ node: ParameterDeclaration) -> Bool {
    return false  // !!!
}

func isExclamationToken(_ node: Node) -> Bool {
    return node.exists && node.kind == .exclamationToken
}

func isOptionalDeclaration(_ declaration: Node) -> Bool {
    return hasQuestionToken(declaration)
}

func isEmptyArrayLiteral(_ expression: Node) -> Bool {
    return expression.kind == .arrayLiteralExpression && expression.elements.nodes.isEmpty
}

func declarationBelongsToPrivateAmbientMember(_ declaration: Node) -> Bool {
    let root = declaration.rootDeclaration
    var memberDeclaration = root
    if root.kind == .parameter {
        memberDeclaration = root.parent
    }
    return isPrivateWithinAmbient(memberDeclaration)
}

func isPrivateWithinAmbient(_ node: Node) -> Bool {
    return (hasModifier(node, .private) || isPrivateIdentifierClassElementDeclaration(node)) && node.flags.has(.ambient)
}

func isTypeAssertion(_ node: Node) -> Bool {
    return isAssertionExpression(node.skippingParentheses)
}

func createSymbolTable(_ symbols: Slice<Symbol>) -> SymbolTable {
    if symbols.isEmpty {
        return .none
    }
    let result = SymbolTable.make()
    for symbol in symbols {
        result.set(symbol.name, symbol)
    }
    return result
}

func compareTypes(_ t1: Type, _ t2: Type) -> Int {
    if t1 == t2 {
        return 0
    }
    if t1.isNone {
        return -1
    }
    if t2.isNone {
        return 1
    }
    if t1.checker != t2.checker {
        fatalError("Cannot compare types from different checkers")
    }
    // First sort in order of increasing type flags values.
    if case let c = getSortOrderFlags(t1) - getSortOrderFlags(t2), c != 0 {
        return c
    }
    // Order named types by name and, in the case of aliased types, by alias type arguments.
    if case let c = compareTypeNames(t1, t2), c != 0 {
        return c
    }
    // We have unnamed types or types with identical names. Now sort by data specific to the type.
    if t1.flags.has(.any | .unknown | .string | .number | .boolean | .bigInt | .esSymbol | .void | .undefined | .null | .never | .nonPrimitive) {
    } else if t1.flags.has(.object) {
        // Only distinguished by type IDs, handled below.
        // Order instantiation expression types without relying on lazy symbol IDs.
        // Order other unnamed or identically named object types by symbol.
        if t1.objectFlags.has(.instantiationExpressionType) && t2.objectFlags.has(.instantiationExpressionType) {
            var declaration1: Node = .none
            var declaration2: Node = .none
            if t1.symbol.exists && !t1.symbol.declarationList.isEmpty {
                declaration1 = t1.symbol.declarationList[0]
            }
            if t2.symbol.exists && !t2.symbol.declarationList.isEmpty {
                declaration2 = t2.symbol.declarationList[0]
            }
            // A single instantiation expression can produce multiple types for union constituents,
            // so compare their source declarations before comparing the shared expression node.
            if case let c = t1.checker.compareNodes(declaration1, declaration2), c != 0 {
                return c
            }
            if case let c = t1.checker.compareNodes(t1.node, t2.node), c != 0 {
                return c
            }
        } else if case let c = t1.checker.compareSymbols(t1.symbol, t2.symbol), c != 0 {
            return c
        }
        // When object types have the same or no symbol, order by kind. We order type references before other kinds.
        if t1.objectFlags.has(.reference) && t2.objectFlags.has(.reference) {
            let r1 = t1
            let r2 = t2
            if r1.target.objectFlags.has(.tuple) && r2.target.objectFlags.has(.tuple) {
                // Tuple types have no associated symbol, instead we order by tuple element information.
                if case let c = compareTupleTypes(r1.target, r2.target), c != 0 {
                    return c
                }
            }
            // Here we know we have references to instantiations of the same type because we have matching targets.
            if r1.node.isNone && r2.node.isNone {
                // Non-deferred type references with the same target are sorted by their type argument lists.
                if case let c = compareTypeLists(t1.typeArguments, t2.typeArguments), c != 0 {
                    return c
                }
            } else {
                // Deferred type references with the same target are ordered by the source location of the reference.
                if case let c = t1.checker.compareNodes(r1.node, r2.node), c != 0 {
                    return c
                }
                // Instantiations of the same deferred type reference are ordered by their associated type mappers
                // (which reflect the mapping of in-scope type parameters to type arguments).
                if case let c = compareTypeMappers(t1.mapper, t2.mapper), c != 0 {
                    return c
                }
            }
        } else if t1.objectFlags.has(.reference) {
            return -1
        } else if t2.objectFlags.has(.reference) {
            return 1
        } else {
            // Order unnamed non-reference object types by kind and instantiation data.
            if case let c = Int((t1.objectFlags & .objectTypeKindMask).raw) - Int((t2.objectFlags & .objectTypeKindMask).raw), c != 0 {
                return c
            }
            if t1.objectFlags.has(.reverseMapped) {
                let r1 = t1
                let r2 = t2
                if case let c = compareTypes(r1.source, r2.source), c != 0 {
                    return c
                }
                if case let c = compareTypes(r1.mappedType, r2.mappedType), c != 0 {
                    return c
                }
                if case let c = compareTypes(r1.constraintType, r2.constraintType), c != 0 {
                    return c
                }
            }
            var m1 = t1.mapper
            var m2 = t2.mapper
            if t1.objectFlags.has(.mapped) {
                // instantiateAnonymousType prepends a fresh type parameter mapping.
                // Compare the effective instantiation, not the identity of that fresh parameter.
                if m1.exists {
                    m1 = m1.when(.composite).m2
                }
                if m2.exists {
                    m2 = m2.when(.composite).m2
                }
            }
            if case let c = compareTypeMappers(m1, m2), c != 0 {
                return c
            }
        }
    } else if t1.flags.has(.union) {
        // Unions are ordered by origin and then constituent type lists.
        let o1 = t1.origin
        let o2 = t2.origin
        if o1.isNone && o2.isNone {
            if case let c = compareTypeLists(t1.types, t2.types), c != 0 {
                return c
            }
        } else if o1.isNone {
            return 1
        } else if o2.isNone {
            return -1
        } else {
            if case let c = compareTypes(o1, o2), c != 0 {
                return c
            }
        }
    } else if t1.flags.has(.intersection) {
        // Intersections are ordered by their constituent type lists.
        if case let c = compareTypeLists(t1.types, t2.types), c != 0 {
            return c
        }
    } else if t1.flags.has(.enum | .enumLiteral | .uniqueESSymbol) {
        // Enum members are ordered by their symbol (and thus their declaration order).
        if case let c = t1.checker.compareSymbols(t1.symbol, t2.symbol), c != 0 {
            return c
        }
    } else if t1.flags.has(.stringLiteral) {
        // String literal types are ordered by their values.
        if case let c = t1.value.text.compare(t2.value.text), c != 0 {
            return c
        }
    } else if t1.flags.has(.numberLiteral) {
        // Numeric literal types are ordered by their values.
        if case let c = compare(t1.value.number, t2.value.number), c != 0 {
            return c
        }
    } else if t1.flags.has(.bigIntLiteral) {
        if case let c = getBigIntLiteralValue(t1).compare(getBigIntLiteralValue(t2)), c != 0 {
            return c
        }
    } else if t1.flags.has(.booleanLiteral) {
        let b1 = t1.value.bool
        let b2 = t2.value.bool
        if b1 != b2 {
            if b1 {
                return 1
            }
            return -1
        }
    } else if t1.flags.has(.typeParameter) {
        if case let c = t1.checker.compareSymbols(t1.symbol, t2.symbol), c != 0 {
            return c
        }
    } else if t1.flags.has(.index) {
        if case let c = compareTypes(t1.target, t2.target), c != 0 {
            return c
        }
        if case let c = Int(t1.indexFlags.raw) - Int(t2.indexFlags.raw), c != 0 {
            return c
        }
    } else if t1.flags.has(.indexedAccess) {
        if case let c = compareTypes(t1.objectType, t2.objectType), c != 0 {
            return c
        }
        if case let c = compareTypes(t1.indexType, t2.indexType), c != 0 {
            return c
        }
    } else if t1.flags.has(.conditional) {
        if case let c = t1.checker.compareNodes(t1.root.node, t2.root.node), c != 0 {
            return c
        }
        if case let c = compareTypeMappers(t1.mapper, t2.mapper), c != 0 {
            return c
        }
    } else if t1.flags.has(.substitution) {
        if case let c = compareTypes(t1.baseType, t2.baseType), c != 0 {
            return c
        }
        if case let c = compareTypes(t1.substitutionConstraint, t2.substitutionConstraint), c != 0 {
            return c
        }
    } else if t1.flags.has(.templateLiteral) {
        if case let c = t1.texts.compare(t2.texts), c != 0 {
            return c
        }
        if case let c = compareTypeLists(t1.types, t2.types), c != 0 {
            return c
        }
    } else if t1.flags.has(.stringMapping) {
        if case let c = compareTypes(t1.target, t2.target), c != 0 {
            return c
        }
    }
    // Fall back to type IDs. This results in type creation order for built-in types.
    return t1.id - t2.id
}

func getSortOrderFlags(_ t: Type) -> Int {
    // Return TypeFlagsEnum for all enum-like unit types (they'll be sorted by their symbols)
    if t.flags.has(.enumLiteral | .enum) && !t.flags.has(.union) {
        return Int(TypeFlags.enum.raw)
    }
    return Int(t.flags.raw)
}

func compareTypeNames(_ t1: Type, _ t2: Type) -> Int {
    let s1 = getTypeNameSymbol(t1)
    let s2 = getTypeNameSymbol(t2)
    if s1 == s2 {
        return compareTypeLists(t1.alias.typeArguments, t2.alias.typeArguments)
    }
    if s1.isNone {
        return 1
    }
    if s2.isNone {
        return -1
    }
    if case let c = s1.name.compare(s2.name), c != 0 {
        return c
    }
    // Keep distinct same-named declarations together before comparing alias arguments or structure.
    return t1.checker.compareSymbols(s1, s2)
}

func getTypeNameSymbol(_ t: Type) -> Symbol {
    if t.alias.exists {
        return t.alias.symbol
    }
    if t.flags.has(.typeParameter | .stringMapping) || t.objectFlags.has(.classOrInterface | .reference) {
        return t.symbol
    }
    return .none
}

func getObjectTypeName(_ t: Type) -> Symbol {
    if t.objectFlags.has(.classOrInterface | .reference) {
        return t.symbol
    }
    return .none
}

func compareTupleTypes(_ t1: Type, _ t2: Type) -> Int {
    if t1 == t2 {
        return 0
    }
    if t1.isReadonlyTuple != t2.isReadonlyTuple {
        return t1.isReadonlyTuple ? 1 : -1
    }
    if t1.elementInfos.count != t2.elementInfos.count {
        return t1.elementInfos.count - t2.elementInfos.count
    }
    for i in 0..<t1.elementInfos.count {
        if case let c = Int(t1.elementInfos[i].flags.raw) - Int(t2.elementInfos[i].flags.raw), c != 0 {
            return c
        }
    }
    for i in 0..<t1.elementInfos.count {
        if case let c = compareElementLabels(t1.elementInfos[i].labeledDeclaration, t2.elementInfos[i].labeledDeclaration), c != 0 {
            return c
        }
    }
    return 0
}

func compareElementLabels(_ n1: Node, _ n2: Node) -> Int {
    if n1 == n2 {
        return 0
    }
    if n1.isNone {
        return -1
    }
    if n2.isNone {
        return 1
    }
    return n1.name.text.compare(n2.name.text)
}

func compareTypeLists(_ s1: Slice<Type>, _ s2: Slice<Type>) -> Int {
    if s1.count != s2.count {
        return s1.count - s2.count
    }
    for (i, t1) in s1.enumerated() {
        if case let c = compareTypes(t1, s2[i]), c != 0 {
            return c
        }
    }
    return 0
}

func compareTypeMappers(_ m1: Mapper, _ m2: Mapper) -> Int {
    if m1 == m2 {
        return 0
    }
    if m1.isNone {
        return 1
    }
    if m2.isNone {
        return -1
    }
    let kind1 = comparableMapperKind(m1.kind)
    let kind2 = comparableMapperKind(m2.kind)
    if kind1 != kind2 {
        return Int(kind1.raw) - Int(kind2.raw)
    }
    switch kind1 {
    case .simple:
        let m1 = m1.when(.simple)
        let m2 = m2.when(.simple)
        if case let c = compareTypes(m1.source, m2.source), c != 0 {
            return c
        }
        return compareTypes(m1.target, m2.target)
    case .list:
        let m1 = m1.when(.list)
        let m2 = m2.when(.list)
        if case let c = compareTypeLists(m1.sources, m2.sources), c != 0 {
            return c
        }
        return compareTypeLists(m1.targets, m2.targets)
    case .merged:
        let m1 = m1.when(.merged)
        let m2 = m2.when(.merged)
        if case let c = compareTypeMappers(m1.m1, m2.m1), c != 0 {
            return c
        }
        return compareTypeMappers(m1.m2, m2.m2)
    default:
        break
    }
    return 0
}

// Only simple, array, and merged mappers have a structural ordering; all other
// kinds compare as equal.
func comparableMapperKind(_ kind: Mapper.Kind) -> Mapper.Kind {
    switch kind {
    case .simple, .list, .merged:
        return kind
    default:
        break
    }
    return .none
}

func getDeclarationModifierFlagsFromSymbol(_ s: Symbol) -> ModifierFlags {
    return getDeclarationModifierFlagsFromSymbolEx(s, false)
}

func getDeclarationModifierFlagsFromSymbolEx(_ s: Symbol, _ isWrite: Bool) -> ModifierFlags {
    if s.checkFlags.has(.synthetic) {
        var accessModifier: ModifierFlags = .none
        if !isWrite && s.checkFlags.has(.containsPublic) || isWrite && s.checkFlags.has(.containsWritePublic) {
            accessModifier = .public
        } else if !isWrite && s.checkFlags.has(.containsProtected) || isWrite && s.checkFlags.has(.containsWriteProtected) {
            accessModifier = .protected
        } else if !isWrite && s.checkFlags.has(.containsPrivate) || isWrite && s.checkFlags.has(.containsWritePrivate) {
            accessModifier = .private
        }
        if s.checkFlags.has(.containsStatic) {
            return accessModifier | .static
        }
        return accessModifier
    }
    if s.valueDeclaration.exists {
        var declaration: Node = .none
        if isWrite {
            declaration = s.declarationList.find({ $0.kind == .setAccessor })
        }
        if declaration.isNone && s.flags.has(.getAccessor) {
            declaration = s.declarationList.find({ $0.kind == .getAccessor })
        }
        if declaration.isNone {
            declaration = s.valueDeclaration
        }
        let flags = declaration.combinedModifierFlags
        if s.parent.exists && s.parent.flags.has(.class) {
            return flags
        }
        return flags & ~.accessibilityModifier
    }
    if s.flags.has(.prototype) {
        return .public | .static
    }
    return .none
}

func isExponentiationOperator(_ kind: Kind) -> Bool {
    return kind == .asteriskAsteriskToken
}

func isMultiplicativeOperator(_ kind: Kind) -> Bool {
    return kind == .asteriskToken || kind == .slashToken || kind == .percentToken
}

func isMultiplicativeOperatorOrHigher(_ kind: Kind) -> Bool {
    return isExponentiationOperator(kind) || isMultiplicativeOperator(kind)
}

func isAdditiveOperator(_ kind: Kind) -> Bool {
    return kind == .plusToken || kind == .minusToken
}

func isAdditiveOperatorOrHigher(_ kind: Kind) -> Bool {
    return isAdditiveOperator(kind) || isMultiplicativeOperatorOrHigher(kind)
}

func isShiftOperator(_ kind: Kind) -> Bool {
    return kind == .lessThanLessThanToken || kind == .greaterThanGreaterThanToken || kind == .greaterThanGreaterThanGreaterThanToken
}

func isShiftOperatorOrHigher(_ kind: Kind) -> Bool {
    return isShiftOperator(kind) || isAdditiveOperatorOrHigher(kind)
}

func isRelationalOperator(_ kind: Kind) -> Bool {
    return kind == .lessThanToken || kind == .lessThanEqualsToken || kind == .greaterThanToken || kind == .greaterThanEqualsToken || kind == .instanceOfKeyword || kind == .inKeyword
}

func isRelationalOperatorOrHigher(_ kind: Kind) -> Bool {
    return isRelationalOperator(kind) || isShiftOperatorOrHigher(kind)
}

func isEqualityOperator(_ kind: Kind) -> Bool {
    return kind == .equalsEqualsToken || kind == .equalsEqualsEqualsToken || kind == .exclamationEqualsToken || kind == .exclamationEqualsEqualsToken
}

func isEqualityOperatorOrHigher(_ kind: Kind) -> Bool {
    return isEqualityOperator(kind) || isRelationalOperatorOrHigher(kind)
}

func isBitwiseOperator(_ kind: Kind) -> Bool {
    return kind == .ampersandToken || kind == .barToken || kind == .caretToken
}

func isBitwiseOperatorOrHigher(_ kind: Kind) -> Bool {
    return isBitwiseOperator(kind) || isEqualityOperatorOrHigher(kind)
}

func isLogicalOperatorOrHigher(_ kind: Kind) -> Bool {
    return isLogicalBinaryOperator(kind) || isBitwiseOperatorOrHigher(kind)
}

func isAssignmentOperatorOrHigher(_ kind: Kind) -> Bool {
    return kind == .questionQuestionToken || isLogicalOperatorOrHigher(kind) || kind.isAssignmentOperator
}

func isBinaryOperator(_ kind: Kind) -> Bool {
    return isAssignmentOperatorOrHigher(kind) || kind == .commaToken
}

func isObjectLiteralType(_ t: Type) -> Bool {
    return t.objectFlags.has(.objectLiteral)
}

func isDeclarationReadonly(_ declaration: Node) -> Bool {
    return declaration.combinedModifierFlags.has(.readonly) && !isParameterPropertyDeclaration(declaration, declaration.parent)
}

func getContainingFunctionOrClassStaticBlock(_ node: Node) -> Node {
    return findAncestor(node.parent, isFunctionLikeOrClassStaticBlockDeclaration)
}

func isNodeDescendantOf(_ node: Node, _ ancestor: Node) -> Bool {
    var node = node
    while node.exists {
        if node == ancestor {
            return true
        }
        node = node.parent
    }
    return false
}

func isTypeUsableAsPropertyName(_ t: Type) -> Bool {
    return t.flags.has(.stringOrNumberLiteralOrUnique)
}

/**
 * Gets the symbolic name for a member from its type.
 */
func getPropertyNameFromType(_ t: Type) -> Text {
    if t.flags.has(.stringLiteral) {
        return t.value.text
    } else if t.flags.has(.numberLiteral) {
        return Text(number: t.value.number)
    } else if t.flags.has(.uniqueESSymbol) {
        return t.name
    }
    fatalError("Unhandled case in getPropertyNameFromType")
}

func isThisProperty(_ node: Node) -> Bool {
    return (node.kind == .propertyAccessExpression || node.kind == .elementAccessExpression) && node.expression.kind == .thisKeyword
}

func isValidNumberString(_ s: Text, _ roundTripOnly: Bool) -> Bool {
    if s.isEmpty {
        return false
    }
    let n = Double(javaScript: s)
    return !n.isNaN && !n.isInfinite && (!roundTripOnly || Text(number: n) == s)
}

func isValidBigIntString(_ s: Text, _ roundTripOnly: Bool) -> Bool {
    if s.isEmpty {
        return false
    }
    let scanner: Scanner! = newScanner()
    scanner.setSkipTrivia(false)
    var success = true
    scanner.setOnError({ (diagnostic: Message!, start: Int, length: Int, args: LiteralValue) -> Void in
        success = false
    })
    scanner.setText(s + Text("n"))
    var result = scanner.scan()
    let negative = result == .minusToken
    if negative {
        result = scanner.scan()
    }
    let flags = scanner.tokenFlags()
    // validate that
    // * scanning proceeded without error
    // * a bigint can be scanned, and that when it is scanned, it is
    // * the full length of the input string (so the scanner is one character beyond the augmented input length)
    // * it does not contain a numeric separator (the `BigInt` constructor does not accept a numeric separator in its input)
    return success && result == .bigIntLiteral && scanner.tokenEnd() == s.count + 1 && !flags.has(.containsSeparator) && (!roundTripOnly || s == pseudoBigIntToString(newPseudoBigInt(parsePseudoBigInt(scanner.tokenValue()), negative)))
}

func isValidESSymbolDeclaration(_ node: Node) -> Bool {
    if node.kind == .variableDeclaration {
        return isVarConst(node) && node.asVariableDeclaration.name.kind == .identifier && isVariableDeclarationInVariableStatement(node)
    }
    if node.kind == .propertyDeclaration {
        return hasReadonlyModifier(node) && hasStaticModifier(node)
    }
    return node.kind == .propertySignature && hasReadonlyModifier(node)
}

func isVariableDeclarationInVariableStatement(_ node: Node) -> Bool {
    return node.parent.kind == .variableDeclarationList && node.parent.parent.kind == .variableStatement
}

func isKnownSymbol(_ symbol: Symbol) -> Bool {
    return isLateBoundName(symbol.name)
}

func isPrivateIdentifierSymbol(_ symbol: Symbol) -> Bool {
    if symbol.isNone {
        return false
    }
    return symbol.name.hasPrefix(SymbolName.prefix + Text("#"))
}

func isLateBoundName(_ name: Text) -> Bool {
    return name.count >= 2 && name[0] == 0xfe && name[1] == 0x40
}

func isObjectOrArrayLiteralType(_ t: Type) -> Bool {
    return t.objectFlags.has(.objectLiteral | .arrayLiteral)
}

func getContainingClassExcludingClassDecorators(_ node: Node) -> Node {
    let decorator = findAncestorOrQuit(node.parent, { (n: Node) -> FindAncestorResult in
        if n.isClassLike {
            return .quit
        }
        if n.kind == .decorator {
            return .true
        }
        return .false
    })
    if decorator.exists && decorator.parent.isClassLike {
        return decorator.parent.containingClass
    }
    if decorator.exists {
        return decorator.containingClass
    }
    return node.containingClass
}

func isThisTypeParameter(_ t: Type) -> Bool {
    return t.flags.has(.typeParameter) && t.isThisType
}

func isClassInstanceProperty(_ node: Node) -> Bool {
    if node.isInJavaScriptFile && isExpandoPropertyDeclaration(node) {
        let left = node.asBinaryExpression.left
        return (!isBindableStaticAccessExpression(left, false) || !isPrototypeAccess(left.expression)) && !isBindableStaticNameExpression(left, true)
    }
    return node.parent.exists && node.parent.isClassLike && node.kind == .propertyDeclaration && !hasAccessorModifier(node)
}

func isThisInitializedObjectBindingExpression(_ node: Node) -> Bool {
    return node.exists && (node.kind == .shorthandPropertyAssignment || node.kind == .propertyAssignment) && node.parent.parent.kind == .binaryExpression && node.parent.parent.asBinaryExpression.operatorToken.kind == .equalsToken && node.parent.parent.asBinaryExpression.right.kind == .thisKeyword
}

func isThisInitializedDeclaration(_ node: Node) -> Bool {
    return node.exists && node.kind == .variableDeclaration && node.initializer.exists && node.initializer.kind == .thisKeyword
}

func isInfinityOrNaNString(_ name: Text) -> Bool {
    return name == "Infinity" || name == "-Infinity" || name == "NaN"
}

func isInAmbientOrTypeNode(_ node: Node) -> Bool {
    return node.flags.has(.ambient) || findAncestor(node, { n in n.kind == .interfaceDeclaration || isTypeOrJSTypeAliasDeclaration(n) || n.kind == .typeLiteral }).exists
}

func isLiteralExpressionOfObject(_ node: Node) -> Bool {
    switch node.kind {
    case .objectLiteralExpression, .arrayLiteralExpression, .regularExpressionLiteral, .functionExpression, .classExpression:
        return true
    default:
        break
    }
    return false
}

func canHaveFlowNode(_ node: Node) -> Bool {
    return node.flowNodeData.exists
}

func isNonNullAccess(_ node: Node) -> Bool {
    return isAccessExpression(node) && node.expression.kind == .nonNullExpression
}

func getBindingElementPropertyName(_ node: Node) -> Node {
    return node.propertyNameOrName
}

func isCallChain(_ node: Node) -> Bool {
    return node.kind == .callExpression && node.flags.has(.optionalChain)
}

func isSuperCall(_ n: Node) -> Bool {
    return n.kind == .callExpression && n.expression.kind == .superKeyword
}

func getMembersOfDeclaration(_ node: Node) -> Slice<Node> {
    switch node.kind {
    case .interfaceDeclaration, .classDeclaration, .classExpression, .typeLiteral:
        return node.members.nodes
    case .objectLiteralExpression:
        return node.properties.nodes
    default:
        break
    }
    return .none
}

func isInRightSideOfImportOrExportAssignment(_ node: Node) -> Bool {
    var node = node
    while node.parent.kind == .qualifiedName {
        node = node.parent
    }
    return node.parent.kind == .importEqualsDeclaration && node.parent.asImportEqualsDeclaration.moduleReference == node || node.parent.kind == .exportAssignment && node.parent.expression == node
}

func isJsxIntrinsicTagName(_ tagName: Node) -> Bool {
    return tagName.kind == .identifier && isIntrinsicJsxName(tagName.text) || tagName.kind == .jsxNamespacedName
}

func getContainingObjectLiteral(_ f: Node) -> Node {
    if (f.kind == .methodDeclaration || f.kind == .getAccessor || f.kind == .setAccessor) && f.parent.kind == .objectLiteralExpression {
        return f.parent
    } else if f.kind == .functionExpression && f.parent.kind == .propertyAssignment {
        return f.parent.parent
    }
    return .none
}

func isImportTypeQualifierPart(_ node: Node) -> Node {
    var node = node
    var parent = node.parent
    while parent.kind == .qualifiedName {
        node = parent
        parent = parent.parent
    }
    if parent.exists && parent.kind == .importType && parent.asImportTypeNode.qualifier == node {
        return parent
    }
    return .none
}

func isInNameOfExpressionWithTypeArgumentsOrHeritageTypeReference(_ node: Node) -> Bool {
    var node = node
    while node.parent.kind == .propertyAccessExpression || node.parent.kind == .qualifiedName {
        node = node.parent
    }
    return node.parent.kind == .expressionWithTypeArguments || isNameOfHeritageClauseTypeReference(node)
}

func getIndexSymbolFromSymbolTable(_ symbolTable: SymbolTable) -> Symbol {
    return symbolTable[SymbolName.index]
}

// Indicates whether the result of an `Expression` will be unused.
// NOTE: This requires a node with a valid `parent` pointer.
func expressionResultIsUnused(_ node: Node) -> Bool {
    var node = node
    while true {
        let parent = node.parent
        // walk up parenthesized expressions, but keep a pointer to the top-most parenthesized expression
        if parent.kind == .parenthesizedExpression {
            node = parent
            continue
        }
        // result is unused in an expression statement, `void` expression, or the initializer or incrementer of a `for` loop
        if parent.kind == .expressionStatement || parent.kind == .voidExpression || parent.kind == .forStatement && (parent.initializer == node || parent.asForStatement.incrementor == node) {
            return true
        }
        if parent.kind == .binaryExpression && parent.asBinaryExpression.operatorToken.kind == .commaToken {
            // left side of comma is always unused
            if node == parent.asBinaryExpression.left {
                return true
            }
            // right side of comma is unused if parent is unused
            node = parent
            continue
        }
        return false
    }
}

func pseudoBigIntToString(_ value: BigIntText) -> Text {
    return value.text
}

func getSuperContainer(_ node: Node, _ stopOnFunctions: Bool) -> Node {
    var node = node
    while true {
        node = node.parent
        if node.isNone {
            return .none
        }
        switch node.kind {
        case .computedPropertyName:
            node = node.parent
        case .functionDeclaration, .functionExpression, .arrowFunction:
            if !stopOnFunctions {
                continue
            }
            fallthrough
        case .propertyDeclaration, .propertySignature, .methodDeclaration, .methodSignature, .constructor, .getAccessor, .setAccessor, .classStaticBlockDeclaration:
            return node
        case .decorator:
            // Decorators are always applied outside of the body of a class or method.
            if node.parent.kind == .parameter && isClassElement(node.parent.parent) {
                // If the decorator's parent is a Parameter, we resolve the this container from
                // the grandparent class declaration.
                node = node.parent.parent
            } else if isClassElement(node.parent) {
                // If the decorator's parent is a class element, we resolve the 'this' container
                // from the parent class declaration.
                node = node.parent
            }
        default:
            break
        }
    }
}

@discardableResult
func forEachYieldExpression(_ body: Node, _ visitor: (Node) -> Bool) -> Bool {
    func traverse(_ node: Node) -> Bool {
        switch node.kind {
        case .yieldExpression:
            if visitor(node) {
                return true
            }
            let operand = node.expression
            if operand.isNone {
                return false
            }
            return traverse(operand)
        case .enumDeclaration, .interfaceDeclaration, .moduleDeclaration, .typeAliasDeclaration:
            break
        // These are not allowed inside a generator now, but eventually they may be allowed
        // as local types. Regardless, skip them to avoid the work.
        default:
            if node.isFunctionLike {
                if node.name.exists && node.name.kind == .computedPropertyName {
                    // Note that we will not include methods/accessors of a class because they would require
                    // first descending into the class. This is by design.
                    return traverse(node.name.expression)
                }
            } else if !isPartOfTypeNode(node) {
                // This is the general case, which should include mostly expressions and statements.
                // Also includes NodeArrays.
                return node.forEachChild(traverse)
            }
        }
        return false
    }
    return traverse(body)
}

func getEnclosingContainer(_ node: Node) -> Node {
    return findAncestor(node.parent, { n in getContainerFlags(n) & .isContainer != 0 })
}

func getDeclarationsOfKind(_ symbol: Symbol, _ kind: Kind) -> Slice<Node> {
    return symbol.declarationList.filtered({ d in d.kind == kind })
}

func hasType(_ node: Node) -> Bool {
    return node.type.exists
}

func getNonRestParameterCount(_ sig: Signature) -> Int {
    return sig.parameters.count - (signatureHasRestParameter(sig) ? 1 : 0)
}

func minAndMax<T: Handle & MapKey>(_ slice: Slice<T>, _ getValue: (T) -> Int) -> (Int, Int) {
    var minValue: Int = 0
    var maxValue: Int = 0
    for (i, element) in slice.enumerated() {
        let value = getValue(element)
        if i == 0 {
            minValue = value
            maxValue = value
        } else {
            minValue = min(minValue, value)
            maxValue = max(maxValue, value)
        }
    }
    return (minValue, maxValue)
}

func rangeOfTypeParameters(_ sourceFile: SourceFileNode, _ typeParameters: NodeList) -> TextRange {
    return TextRange(typeParameters.pos - 1, min(sourceFile.source.count, skipTrivia(sourceFile.source, typeParameters.end) + 1))
}

func tryGetPropertyAccessOrIdentifierToString(_ expr: Node) -> Text {
    if expr.kind == .propertyAccessExpression {
        let baseStr = tryGetPropertyAccessOrIdentifierToString(expr.expression)
        if !baseStr.isEmpty {
            return baseStr + Text(".") + entityNameToString(expr.name)
        }
    } else if expr.kind == .elementAccessExpression {
        let baseStr = tryGetPropertyAccessOrIdentifierToString(expr.expression)
        if !baseStr.isEmpty && isPropertyName(expr.asElementAccessExpression.argumentExpression) {
            return baseStr + Text(".") + getPropertyNameForPropertyNameNode(expr.asElementAccessExpression.argumentExpression)
        }
    } else if expr.kind == .identifier {
        return expr.text
    } else if expr.kind == .jsxNamespacedName {
        return entityNameToString(expr)
    }
    return Text.none
}

func allDeclarationsInSameSourceFile(_ symbol: Symbol) -> Bool {
    if symbol.declarationList.count > 1 {
        var sourceFile: SourceFileNode = .none
        for (i, d) in symbol.declarationList.enumerated() {
            if i == 0 {
                sourceFile = d.sourceFile
            } else if d.sourceFile != sourceFile {
                return false
            }
        }
    }
    return true
}

func containsNonMissingUndefinedType(_ c: Checker!, _ t: Type) -> Bool {
    var candidate: Type = .none
    if t.flags.has(.union) {
        candidate = t.types[0]
    } else {
        candidate = t
    }
    return candidate.flags.has(.undefined) && candidate != c.missingType
}

func getAnyImportSyntax(_ node: Node) -> Node {
    var importNode: Node = .none
    switch node.kind {
    case .importEqualsDeclaration:
        importNode = node
    case .importClause:
        importNode = node.parent
    case .namespaceImport:
        importNode = node.parent.parent
    case .importSpecifier:
        importNode = node.parent.parent.parent
    default:
        return .none
    }
    return importNode
}

// A reserved member name consists of the byte 0xFE (which is an invalid UTF-8 encoding) followed by one or more
// characters where the first character is not '@' or '#'. The '@' character indicates that the name is denoted by
// a well known ES Symbol instance and the '#' character indicates that the name is a PrivateIdentifier.
func isReservedMemberName(_ name: Text) -> Bool {
    return name.count >= 2 && name[0] == 0xfe && name[1] != 0x40 && name[1] != 0x23
}

func introducesArgumentsExoticObject(_ node: Node) -> Bool {
    switch node.kind {
    case .methodDeclaration, .methodSignature, .constructor, .getAccessor, .setAccessor, .functionDeclaration, .functionExpression:
        return true
    default:
        break
    }
    return false
}

func symbolsToArray(_ symbols: SymbolTable) -> Slice<Symbol> {
    var result: Slice<Symbol> = .none
    for (id, symbol) in symbols {
        if !isReservedMemberName(id) {
            result.append(symbol)
        }
    }
    return result
}

func skipAlias(_ symbol: Symbol, _ checker: Checker!) -> Symbol {
    if symbol.flags.has(.alias) {
        return checker.getAliasedSymbol(symbol)
    }
    return symbol
}

// True if the symbol is for an external module, as opposed to a namespace.
func isExternalModuleSymbol(_ moduleSymbol: Symbol) -> Bool {
    return moduleSymbol.isExternalModule
}

func valueToString(_ value: LiteralValue) -> Text {
    switch value {
    case .string(let value):
        return Text("\"") + escapeString(value, 0x22) + Text("\"")
    case .number(let value):
        return Text(number: value)
    case .bool(let value):
        return value ? Text("true") : Text("false")
    case let value as BigIntText:
        return value.text + Text("n")
    default:
        break
    }
    fatalError("unhandled value type in valueToString")
}

func nodeStartsNewLexicalEnvironment(_ node: Node) -> Bool {
    switch node.kind {
    case .constructor, .functionExpression, .functionDeclaration, .arrowFunction, .methodDeclaration, .getAccessor, .setAccessor, .moduleDeclaration, .sourceFile:
        return true
    default:
        break
    }
    return false
}

// CreateModuleNotFoundChain computes the diagnostic message and arguments for a module-not-found
// error chain entry. This is shared between the checker (initial diagnostic creation) and the
// incremental builder (repopulation of cached diagnostics).
// Mirrors createModuleNotFoundChain in the TypeScript compiler's utilities.ts.
func createModuleNotFoundChain(_ program: Program!, _ file: SourceFileNode, _ moduleReference: Text, _ mode: ModuleKind, _ packageName: Text) -> DiagnosticDetails {
    var packageName = packageName
    let resolvedModule: ResolvedModule! = program.getResolvedModule(file, moduleReference, mode)
    if resolvedModule != nil && !resolvedModule.alternateResult.isEmpty {
        if resolvedModule.alternateResult.containsLowercaseDirectorySequence(Text("/node_modules/@types/")) {
            packageName = Text("@types/") + mangleScopedPackageName(packageName)
        }
        return DiagnosticDetails(message: .there_are_types_at_0_but_this_result_could_not_be_resolved_when_respecting_package_json_exports_The_1_library_may_need_to_update_its_package_json_or_typings, args: .of(.string(resolvedModule.alternateResult), .string(packageName)))
    }
    let packagesMap = program.getPackagesMap()
    if case let (_, ok) = packagesMap.lookup(getTypesPackageName(packageName)), ok {
        return DiagnosticDetails(message: .if_the_0_package_actually_exposes_this_module_consider_sending_a_pull_request_to_amend_https_Colon_Slash_Slashgithub_com_SlashDefinitelyTyped_SlashDefinitelyTyped_Slashtree_Slashmaster_Slashtypes_Slash_1, args: .of(.string(packageName), .string(mangleScopedPackageName(packageName))))
    }
    if packagesMap[packageName] {
        return DiagnosticDetails(message: .if_the_0_package_actually_exposes_this_module_try_adding_a_new_declaration_d_ts_file_containing_declare_module_1, args: .of(.string(packageName), .string(moduleReference)))
    }
    return DiagnosticDetails(message: .try_npm_i_save_dev_types_Slash_1_if_it_exists_or_add_a_new_declaration_d_ts_file_containing_declare_module_0, args: .of(.string(moduleReference), .string(mangleScopedPackageName(packageName))))
}

// CreateModeMismatchDetails computes the diagnostic message and arguments for a mode-mismatch
// error chain entry. This is shared between the checker (initial diagnostic creation) and the
// incremental builder (repopulation of cached diagnostics).
// Mirrors createModeMismatchDetails in the TypeScript compiler's utilities.ts.
func createModeMismatchDetails(_ program: Program!, _ file: SourceFileNode) -> DiagnosticDetails {
    let ext = file.fileName.extension
    let targetExt = ext == extensionTs ? extensionMts : ext == extensionJs ? extensionMjs : Text.none
    let meta = program.getSourceFileMetaData(file.fileName)
    let packageJsonType = meta.packageJsonType
    let packageJsonDirectory = meta.packageJsonDirectory
    if !packageJsonDirectory.isEmpty && packageJsonType.isEmpty {
        if !targetExt.isEmpty {
            return DiagnosticDetails(message: .to_convert_this_file_to_an_ECMAScript_module_change_its_file_extension_to_0_or_add_the_field_type_Colon_module_to_1, args: .of(.string(targetExt), .string(packageJsonDirectory.resolveFile(Text("package.json")).asString)))
        }
        return DiagnosticDetails(message: .to_convert_this_file_to_an_ECMAScript_module_add_the_field_type_Colon_module_to_0, args: .of(.string(packageJsonDirectory.resolveFile(Text("package.json")).asString)))
    }
    if !targetExt.isEmpty {
        return DiagnosticDetails(message: .to_convert_this_file_to_an_ECMAScript_module_change_its_file_extension_to_0_or_create_a_local_package_json_file_with_type_Colon_module, args: .of(.string(targetExt)))
    }
    return DiagnosticDetails(message: .to_convert_this_file_to_an_ECMAScript_module_create_a_local_package_json_file_with_type_Colon_module, args: .none)
}

func walkUpOuterExpressions(_ node: Node) -> Node {
    var parent = node.parent
    while parent.exists && isOuterExpression(parent, .all) {
        parent = parent.parent
    }
    return parent
}

func getSetAccessorValueParameter(_ accessor: Node) -> Node {
    let parameters = accessor.parameters.nodes
    if !parameters.isEmpty {
        let hasThis = parameters.count == 2 && isThisParameter(parameters[0])
        return parameters[hasThis ? 1 : 0]
    }
    return .none
}

func quotedAndCommaSeparated(_ items: Slice<Text>) -> Text {
    return items.mapped({ item in Text("'") + item + Text("'") }).joined(Text(", "))
}

extension Checker {
    func isOptionalParameter(_ node: Node) -> Bool {
        // !!! TODO: JSDoc support
        if node.kind == .parameter && node.questionToken.exists {
            return true
        }
        if !(node.kind == .parameter) {
            return false
        }
        if node.initializer.exists {
            let signature = getSignatureFromDeclaration(node.parent)
            let parameterIndex = node.parent.parameters.nodes.findIndex({ p in p == node })
            assert(parameterIndex >= 0)
            // Only consider syntactic or instantiated parameters as optional, not `void` parameters as this function is used
            // in grammar checks and checking for `void` too early results in parameter types widening too early
            // and causes some noImplicitAny errors to be lost.
            return parameterIndex >= getMinArgumentCountEx(signature, .strongArityForUntypedJS | .voidIsNonOptional)
        }
        let iife = getImmediatelyInvokedFunctionExpression(node.parent)
        if iife.exists {
            let parameterIndex = node.parent.parameters.nodes.findIndex({ p in p == node })
            return node.type.isNone && node.asParameterDeclaration.dotDotDotToken.isNone && parameterIndex >= getEffectiveCallArguments(iife).count
        }
        return false
    }

    func sortSymbols(_ symbols: Slice<Symbol>) {
        symbols.sort(compareSymbols)
    }

    func compareSymbolsWorker(_ s1: Symbol, _ s2: Symbol) -> Int {
        if s1 == s2 {
            return 0
        }
        if s1.isNone {
            return 1
        }
        if s2.isNone {
            return -1
        }
        if !s1.declarationList.isEmpty && !s2.declarationList.isEmpty {
            if case let r = compareNodes(s1.declarationList[0], s2.declarationList[0]), r != 0 {
                return r
            }
        } else if !s1.declarationList.isEmpty {
            return -1
        } else if !s2.declarationList.isEmpty {
            return 1
        }
        if case let r = s1.name.compare(s2.name), r != 0 {
            return r
        }
        // Fall back to symbol IDs. This is a last resort that should happen only when symbols have
        // no declaration and duplicate names.
        return compare(Int(s1.raw), Int(s2.raw))
    }

    func compareNodes(_ n1: Node, _ n2: Node) -> Int {
        if n1 == n2 {
            return 0
        }
        if n1.isNone {
            return 1
        }
        if n2.isNone {
            return -1
        }
        if n1.parent.exists && n1.parent == n2.parent {
            return n1.pos - n2.pos
        }
        let s1 = n1.sourceFile
        let s2 = n2.sourceFile
        if s1 != s2 {
            let f1 = fileIndexMap[s1]
            let f2 = fileIndexMap[s2]
            // Order by index of file in the containing program
            return f1 - f2
        }
        // In the same file, order by source position
        return n1.pos - n2.pos
    }

    func getTemporaryTypeSet() -> TemporaryTypeSet! {
        var set: TemporaryTypeSet! = freeTypeSets
        if set == nil {
            set = TemporaryTypeSet()
            set.values = set.inline.emptied
        } else {
            freeTypeSets = set.next
            set.next = nil
        }
        return set
    }

    func releaseTemporaryTypeSet(_ set: TemporaryTypeSet!) {
        set.values.removeAll()
        if set.values.capacity > set.inline.count {
            set.inline.removeAll()
        }
        set.valuesByKey.removeAll()
        // Do not retain arbitrarily large temporary unions and their dedup maps.
        if set.values.capacity > 4096 {
            set.values = set.inline.emptied
            set.valuesByKey = .none
        } else {
            set.values = set.values.emptied
        }
        set.next = freeTypeSets
        freeTypeSets = set
    }

    func getTemporaryPropertyCounts() -> TemporaryPropertyCounts {
        let counts = freePropertyCounts
        if counts.isNone {
            return TemporaryPropertyCounts.make()
        }
        freePropertyCounts = counts.next
        counts.next = .none
        return counts
    }

    func releaseTemporaryPropertyCounts(_ counts: TemporaryPropertyCounts) {
        let size = counts.size
        counts.clear()
        // Recursive reductions borrow separate maps. Do not retain unusually
        // large property tables or references to their names in the free list.
        if size > 4096 {
            return
        }
        counts.next = freePropertyCounts
        freePropertyCounts = counts
    }

    func isConstantVariable(_ symbol: Symbol) -> Bool {
        return symbol.flags.has(.variable) && getDeclarationNodeFlagsFromSymbol(symbol).has(.constant)
    }

    func isParameterOrMutableLocalVariable(_ symbol: Symbol) -> Bool {
        // Return true if symbol is a parameter, a catch clause variable, or a mutable local variable
        if symbol.valueDeclaration.exists {
            let declaration = symbol.valueDeclaration.rootDeclaration
            return declaration.exists && (declaration.kind == .parameter || declaration.kind == .variableDeclaration && (declaration.parent.kind == .catchClause || isMutableLocalVariableDeclaration(declaration)))
        }
        return false
    }

    func isMutableLocalVariableDeclaration(_ declaration: Node) -> Bool {
        // Return true if symbol is a non-exported and non-global `let` variable
        return declaration.parent.flags.has(.let) && !(declaration.combinedModifierFlags.has(.export) || declaration.parent.parent.kind == .variableStatement && isGlobalSourceFile(declaration.parent.parent.parent))
    }

    func callLikeExpressionMayHaveTypeArguments(_ node: Node) -> Bool {
        return isCallOrNewExpression(node) || node.kind == .taggedTemplateExpression || isJsxOpeningLikeElement(node)
    }

    func isCanceled() -> Bool {
        return ctx.exists && ctx.err().exists
    }

    func checkNotCanceled() {
        if wasCanceled {
            fatalError("Checker was previously cancelled")
        }
    }

    func getPackagesMap() -> Map<Text, Bool> {
        if packagesMap.isNone {
            packagesMap = Map<Text, Bool>.make()
            let resolvedModules = program.getResolvedModules()
            for (_, resolvedModulesInFile) in resolvedModules {
                for (_, module) in resolvedModulesInFile {
                    if !module.packageId.name.isEmpty {
                        packagesMap[module.packageId.name] = packagesMap[module.packageId.name] || module.extension == extensionDts
                    }
                }
            }
        }
        return packagesMap
    }

    func typesPackageExists(_ packageName: Text) -> Bool {
        let packagesMap = getPackagesMap()
        let (_, ok) = packagesMap.lookup(getTypesPackageName(packageName))
        return ok
    }

    func packageBundlesTypes(_ packageName: Text) -> Bool {
        let packagesMap = getPackagesMap()
        let (hasTypes, _) = packagesMap.lookup(packageName)
        return hasTypes
    }

    // Determines whether a did-you-mean error should be a suggestion in an unchecked JS file.
    // Only applies to unchecked JS files without checkJS, // @ts-check or // @ts-nocheck
    // It does not suggest when the suggestion:
    // - Is from a global file that is different from the reference file, or
    // - (optionally) Is a class, or is a this.x property access expression
    func isUncheckedJSSuggestion(_ node: Node, _ suggestion: Symbol, _ excludeClasses: Bool) -> Bool {
        let file = node.sourceFile
        if file.exists {
            if compilerOptions.checkJs.isUnknown && file.checkJsDirective == nil && (file.scriptKind == .js || file.scriptKind == .jsx) {
                var declarationFile: SourceFileNode = .none
                if suggestion.exists {
                    if case let firstDeclaration = suggestion.declarationList.first, firstDeclaration.exists {
                        declarationFile = firstDeclaration.sourceFile
                    }
                }
                let suggestionHasNoExtendsOrDecorators = suggestion.isNone || suggestion.valueDeclaration.isNone || !suggestion.valueDeclaration.isClassLike || !getExtendsHeritageClauseElements(suggestion.valueDeclaration).isEmpty || classOrConstructorParameterIsDecorated(false, suggestion.valueDeclaration)
                return !(file != declarationFile && declarationFile.exists && isGlobalSourceFile(declarationFile)) && !(excludeClasses && suggestion.exists && suggestion.flags.has(.class) && suggestionHasNoExtendsOrDecorators) && !(node.exists && excludeClasses && node.kind == .propertyAccessExpression && node.expression.kind == .thisKeyword && suggestionHasNoExtendsOrDecorators)
            }
        }
        return false
    }

    // Returns if a type is or consists of a JSLiteral object type
    // In addition to objects which are directly literals,
    // * unions where every element is a jsliteral
    // * intersections where at least one element is a jsliteral
    // * and instantiable types constrained to a jsliteral
    // Should all count as literals and not print errors on access or assignment of possibly existing properties.
    // This mirrors the behavior of the index signature propagation, to which this behaves similarly (but doesn't affect assignability or inference).
    func isJSLiteralType(_ t: Type) -> Bool {
        if noImplicitAny {
            return false
            // Flag is meaningless under `noImplicitAny` mode
        }
        if t.objectFlags.has(.jsLiteral) {
            return true
        }
        if t.flags.has(.union) {
            return t.types.every(isJSLiteralType)
        }
        if t.flags.has(.intersection) {
            return t.types.some(isJSLiteralType)
        }
        if t.flags.has(.instantiable) {
            let constraint = getResolvedBaseConstraint(t, .none)
            return constraint != t && isJSLiteralType(constraint)
        }
        return false
    }
}

extension TemporaryPropertyCounts {
    func add(_ name: Text) {
        if case let (i, ok) = indices.lookup(name), ok {
            entries[i].count += 1
            return
        }
        addNew(name)
    }

    // AddNew adds a name known not to have been added yet, skipping the lookup.
    func addNew(_ name: Text) {
        if indices.isNone {
            indices = Map<Text, Int>.make()
        }
        indices[name] = entries.count
        entries.append(PropertyCount.make(name: name, count: 1))
    }

    func count(_ name: Text) -> Int {
        if case let (i, ok) = indices.lookup(name), ok {
            return entries[i].count
        }
        return 0
    }

    var size: Int {
        return entries.count
    }

    func clear() {
        entries.removeAll()
        entries = entries.emptied
        indices.removeAll()
    }
}

extension OrderedSet {
    func contains(_ value: T) -> Bool {
        if valuesByKey.isNone {
            return values.contains(value)
        }
        let (_, ok) = valuesByKey.lookup(value)
        return ok
    }

    func add(_ value: T) {
        values.append(value)
        // Small sets are served by a linear scan over values; only materialize the map once the set
        // grows large enough for hashing to win.
        if valuesByKey.isNone {
            if values.count <= orderedSetMapThreshold {
                return
            }
            valuesByKey = Map<T, Bool>.make()
            for v in values.prefix(values.count - 1) {
                valuesByKey[v] = Bool()
            }
        }
        valuesByKey[value] = Bool()
    }

    // replace preserves order. The caller must ensure newValue is not already in the set.
    func replace(_ oldValue: T, _ newValue: T) -> Bool {
        if !contains(oldValue) {
            return false
        }
        values[values.index(of: oldValue)] = newValue
        if valuesByKey.exists {
            valuesByKey.remove(oldValue)
            valuesByKey[newValue] = Bool()
        }
        return true
    }
}
