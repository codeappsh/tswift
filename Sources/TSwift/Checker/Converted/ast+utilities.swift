func isExternalOrCommonJSModule(_ file: SourceFileNode) -> Bool {
    return file.externalModuleIndicator.exists || file.commonJSModuleIndicator.exists
}

func isGlobalScopeAugmentation(_ node: Node) -> Bool {
    return node.kind == .moduleDeclaration && node.asModuleDeclaration.keyword == .globalKeyword
}

func isAmbientModuleSymbolName(_ s: Text) -> Bool {
    let (_, ok) = tryGetAmbientModuleNameFromSymbolName(s)
    return ok
}

func isTypeDeclaration(_ node: Node) -> Bool {
    switch node.kind {
    case .typeParameter, .classDeclaration, .interfaceDeclaration, .typeAliasDeclaration, .jsTypeAliasDeclaration, .enumDeclaration:
        return true
    case .importClause:
        return node.isTypeOnly && node.asImportClause.name.exists
    case .importSpecifier, .exportSpecifier:
        return node.parent.parent.isTypeOnly
    default:
        return false
    }
}

func isStatic(_ node: Node) -> Bool {
    // https://tc39.es/ecma262/#sec-static-semantics-isstatic
    return isClassElement(node) && hasStaticModifier(node) || node.kind == .classStaticBlockDeclaration
}

func isAmbientModule(_ node: Node) -> Bool {
    return node.kind == .moduleDeclaration && (node.asModuleDeclaration.name.kind == .stringLiteral || isGlobalScopeAugmentation(node))
}

func nodeKindIs(_ node: Node, _ kinds: Slice<Kind>) -> Bool {
    return kinds.contains(node.kind)
}

func isTypeOnlyImportDeclaration(_ node: Node) -> Bool {
    switch node.kind {
    case .importSpecifier:
        return node.isTypeOnly || node.parent.parent.isTypeOnly
    case .namespaceImport:
        return node.parent.isTypeOnly
    case .importClause, .importEqualsDeclaration:
        return node.isTypeOnly
    default:
        break
    }
    return false
}

func isValidTypeOnlyAliasUseSite(_ useSite: Node) -> Bool {
    return useSite.flags.has(.ambient | .jsDoc) || isPartOfTypeQuery(useSite) || isIdentifierInNonEmittingHeritageClause(useSite) || isPartOfPossiblyValidTypeOrAbstractComputedPropertyName(useSite) || !(isExpressionNode(useSite) || isShorthandPropertyNameUseSite(useSite))
}

func getNameOfDeclaration(_ declaration: Node) -> Node {
    if declaration.isNone {
        return .none
    }
    let nonAssignedName = getNonAssignedNameOfDeclaration(declaration)
    if nonAssignedName.exists {
        return nonAssignedName
    }
    if declaration.kind == .functionExpression || declaration.kind == .arrowFunction || declaration.kind == .classExpression {
        return getAssignedName(declaration)
    }
    return .none
}

func isBlockOrCatchScoped(_ declaration: Node) -> Bool {
    return declaration.combinedFlags.has(.blockScoped) || isCatchClauseVariableDeclarationOrBindingElement(declaration)
}

// Walks up the parents of a node to find the ancestor that matches the kind
func findAncestorKind(_ node: Node, _ kind: Kind) -> Node {
    var node = node
    while node.exists {
        if node.kind == kind {
            return node
        }
        node = node.parent
    }
    return .none
}

func isParameterPropertyDeclaration(_ node: Node, _ parent: Node) -> Bool {
    return node.kind == .parameter && hasSyntacticModifier(node, .parameterPropertyModifier) && parent.kind == .constructor
}

func isAccessor(_ node: Node) -> Bool {
    return node.kind == .getAccessor || node.kind == .setAccessor
}

// Walks up the parents of a node to find the ancestor that matches the callback
func findAncestor(_ node: Node, _ callback: (Node) -> Bool) -> Node {
    var node = node
    while node.exists {
        if callback(node) {
            return node
        }
        node = node.parent
    }
    return .none
}

func getEnclosingBlockScopeContainer(_ node: Node) -> Node {
    return findAncestor(node.parent, { current in isBlockScope(current, current.parent) })
}

func getImmediatelyInvokedFunctionExpression(_ fn: Node) -> Node {
    if isFunctionExpressionOrArrowFunction(fn) {
        var prev = fn
        var parent = fn.parent
        while parent.kind == .parenthesizedExpression {
            prev = parent
            parent = parent.parent
        }
        if parent.kind == .callExpression && parent.expression == prev {
            return parent
        }
    }
    return .none
}

// Walks up the parents of a node to find the ancestor that matches the callback
func findAncestorOrQuit(_ node: Node, _ callback: (Node) -> FindAncestorResult) -> Node {
    var node = node
    while node.exists {
        switch callback(node) {
        case .quit:
            return .none
        case .true:
            return node
        default:
            break
        }
        node = node.parent
    }
    return .none
}

func toFindAncestorResult(_ b: Bool) -> FindAncestorResult {
    if b {
        return .true
    }
    return .false
}

func isForInOrOfStatement(_ node: Node) -> Bool {
    return node.exists && (node.kind == .forInStatement || node.kind == .forOfStatement)
}

// Returns true for nodes that are considered executable for the purposes of unreachable code detection.
func isPotentiallyExecutableNode(_ node: Node) -> Bool {
    if Kind.firstStatement <= node.kind && node.kind <= .lastStatement {
        if node.kind == .variableStatement {
            let declarationList = node.asVariableStatement.declarationList
            if declarationList.combinedFlags.has(.blockScoped) {
                return true
            }
            let declarations = declarationList.asVariableDeclarationList.declarations.nodes
            return declarations.some({ d in d.initializer.exists })
        }
        return true
    }
    return node.kind == .classDeclaration || node.kind == .enumDeclaration || node.kind == .moduleDeclaration
}

func isEnumConst(_ node: Node) -> Bool {
    return node.combinedModifierFlags.has(.const)
}

func isInstantiatedModule(_ node: Node, _ preserveConstEnums: Bool) -> Bool {
    let moduleState = getModuleInstanceState(node)
    return moduleState == .instantiated || (preserveConstEnums && moduleState == .constEnumOnly)
}

func isInstanceOfExpression(_ node: Node) -> Bool {
    return node.kind == .binaryExpression && node.asBinaryExpression.operatorToken.kind == .instanceOfKeyword
}

// GetHostSignatureFromJSDoc returns the function-like declaration that hosts the JSDoc comment
// containing the given node. This is used to resolve @link references to parameters.
func getHostSignatureFromJSDoc(_ node: Node) -> Node {
    let host = getJSDocHost(node)
    if host.isNone {
        return .none
    }
    // !!! Strada's getEffectiveJSDocHost applies JS assignment pattern transforms (getSourceOfAssignment, getSourceOfDefaultedAssignment, etc.) not yet ported
    if host.kind == .propertySignature && host.type.exists && host.type.isFunctionLike {
        return host.type
    }
    if host.isFunctionLike {
        return host
    }
    return .none
}

func isEntityName(_ node: Node) -> Bool {
    return node.kind == .identifier || node.kind == .qualifiedName
}

func hasSyntacticModifier(_ node: Node, _ flags: ModifierFlags) -> Bool {
    return node.modifierFlags.has(flags)
}

func isBindingPattern(_ node: Node) -> Bool {
    return node.kind == .objectBindingPattern || node.kind == .arrayBindingPattern
}

func getContainingFunction(_ node: Node) -> Node {
    return findAncestor(node.parent, { $0.isFunctionLike })
}

func getClassExtendsHeritageElement(_ node: Node) -> Node {
    let heritageElements = getHeritageElements(node, .extendsKeyword)
    if !heritageElements.isEmpty {
        return heritageElements[0]
    }
    return .none
}

// Descends into an expression, skipping past "outer expressions" of the provided kinds
func skipOuterExpressions(_ node: Node, _ kinds: OuterExpressionKinds) -> Node {
    var node = node
    while isOuterExpression(node, kinds) {
        if node.kind == .binaryExpression {
            node = node.asBinaryExpression.right
        } else {
            node = node.expression
        }
    }
    return node
}

func isPrivateIdentifierClassElementDeclaration(_ node: Node) -> Bool {
    return (node.kind == .propertyDeclaration || isMethodOrAccessor(node)) && node.name.kind == .privateIdentifier
}

// Walks up the parents of a parenthesized expression to find the containing node
func walkUpParenthesizedExpressions(_ node: Node) -> Node {
    var node = node
    while node.exists && node.kind == .parenthesizedExpression {
        node = node.parent
    }
    return node
}

func getDeclarationOfKind(_ symbol: Symbol, _ kind: Kind) -> Node {
    for declaration in symbol.declarationList {
        if declaration.kind == kind {
            return declaration
        }
    }
    return .none
}

func isAssertionExpression(_ node: Node) -> Bool {
    let kind = node.kind
    return kind == .typeAssertionExpression || kind == .asExpression
}

func hasStaticModifier(_ node: Node) -> Bool {
    return hasSyntacticModifier(node, .static)
}

func hasAccessorModifier(_ node: Node) -> Bool {
    return hasSyntacticModifier(node, .accessor)
}

func isPropertyNameLiteral(_ node: Node) -> Bool {
    switch node.kind {
    case .identifier, .stringLiteral, .noSubstitutionTemplateLiteral, .numericLiteral:
        return true
    default:
        break
    }
    return false
}

func isFunctionOrModuleBlock(_ node: Node) -> Bool {
    return node.kind == .sourceFile || node.kind == .moduleBlock || node.kind == .block && node.parent.isFunctionLike
}

func isLogicalOrCoalescingBinaryExpression(_ expr: Node) -> Bool {
    return expr.kind == .binaryExpression && isLogicalOrCoalescingBinaryOperator(expr.asBinaryExpression.operatorToken.kind)
}

func isModuleExportsAccessExpression(_ node: Node) -> Bool {
    if isAccessExpression(node) && isModuleIdentifier(node.expression) {
        if case let name = getElementOrPropertyAccessName(node), name.exists {
            return name.text == "exports"
        }
    }
    return false
}

func getImplementsHeritageClauseElements(_ node: Node) -> Slice<Node> {
    return getHeritageElements(node, .implementsKeyword)
}

func isEntityNameExpression(_ node: Node) -> Bool {
    return isEntityNameExpressionEx(node, false)
}

func getClassLikeDeclarationOfSymbol(_ symbol: Symbol) -> Node {
    return symbol.declarationList.find({ $0.isClassLike })
}

func findConstructorDeclaration(_ node: Node) -> Node {
    for member in node.members.nodes {
        if member.kind == .constructor && member.body.isPresent {
            return member
        }
    }
    return .none
}

func hasAmbientModifier(_ node: Node) -> Bool {
    return hasSyntacticModifier(node, .ambient)
}

func hasAbstractModifier(_ node: Node) -> Bool {
    return hasSyntacticModifier(node, .abstract)
}

func isClassElement(_ node: Node) -> Bool {
    switch node.kind {
    case .constructor, .propertyDeclaration, .methodDeclaration, .getAccessor, .setAccessor, .indexSignature, .classStaticBlockDeclaration, .semicolonClassElement:
        return true
    default:
        break
    }
    return false
}

func getExtendsHeritageClauseElements(_ node: Node) -> Slice<Node> {
    return getHeritageElements(node, .extendsKeyword)
}

func isExternalModuleAugmentation(_ node: Node) -> Bool {
    return isAmbientModule(node) && isModuleAugmentationExternal(node)
}

func isGlobalSourceFile(_ node: Node) -> Bool {
    return node.kind == .sourceFile && !isExternalOrCommonJSModule(node.asSourceFile)
}

func isModuleWithStringLiteralName(_ node: Node) -> Bool {
    return node.kind == .moduleDeclaration && node.name.kind == .stringLiteral
}

func getModuleInstanceState(_ node: Node) -> ModuleInstanceState {
    return getModuleInstanceState(node, .none, .none)
}

func isInternalModuleImportEqualsDeclaration(_ node: Node) -> Bool {
    return node.kind == .importEqualsDeclaration && node.asImportEqualsDeclaration.moduleReference.kind != .externalModuleReference
}

func getImportAttributes(_ node: Node) -> Node {
    switch node.kind {
    case .importDeclaration, .jsImportDeclaration:
        return node.asImportDeclaration.attributes
    case .exportDeclaration:
        return node.asExportDeclaration.attributes
    case .importType:
        return node.asImportTypeNode.attributes
    default:
        break
    }
    fatalError("\(Text("Unhandled case in getImportAttributes: ") + Text(node.kind.text))")
}

func getExternalModuleName(_ node: Node) -> Node {
    switch node.kind {
    case .importDeclaration, .jsImportDeclaration, .exportDeclaration:
        return node.moduleSpecifier
    case .importEqualsDeclaration:
        if node.asImportEqualsDeclaration.moduleReference.kind == .externalModuleReference {
            return node.asImportEqualsDeclaration.moduleReference.expression
        }
        return .none
    case .importType:
        return getImportTypeNodeLiteral(node)
    case .callExpression:
        return node.arguments.nodes.first
    case .moduleDeclaration:
        if node.asModuleDeclaration.name.kind == .stringLiteral {
            return node.asModuleDeclaration.name
        }
        return .none
    default:
        break
    }
    fatalError("Unhandled case in getExternalModuleName")
}

func moduleExportNameIsDefault(_ node: Node) -> Bool {
    return node.text == SymbolName.default
}

func isExclusivelyTypeOnlyImportOrExport(_ node: Node) -> Bool {
    switch node.kind {
    case .exportDeclaration:
        return node.isTypeOnly
    case .importDeclaration, .jsImportDeclaration:
        if case let importClause = node.importClause, importClause.exists {
            return importClause.asImportClause.isTypeOnly
        }
    case .jsDocImportTag:
        if case let importClause = node.importClause, importClause.exists {
            return importClause.asImportClause.isTypeOnly
        }
    default:
        break
    }
    return false
}

func isImportCall(_ node: Node) -> Bool {
    if !(node.kind == .callExpression) {
        return false
    }
    let e = node.expression
    return e.kind == .importKeyword || isImportPhaseMetaProperty(e)
}

func isLiteralImportTypeNode(_ node: Node) -> Bool {
    return node.kind == .importType && node.asImportTypeNode.argument.kind == .literalType && node.asImportTypeNode.argument.asLiteralTypeNode.literal.kind == .stringLiteral
}

func getFirstIdentifier(_ node: Node) -> Node {
    switch node.kind {
    case .identifier:
        return node
    case .qualifiedName:
        return getFirstIdentifier(node.asQualifiedName.left)
    case .propertyAccessExpression:
        return getFirstIdentifier(node.asPropertyAccessExpression.expression)
    default:
        break
    }
    fatalError("Unhandled case in GetFirstIdentifier")
}

func hasImportAttributes(_ node: Node) -> Bool {
    switch node.kind {
    case .importDeclaration, .jsImportDeclaration, .exportDeclaration, .importType:
        return true
    default:
        break
    }
    return false
}

func getDeclarationContainer(_ node: Node) -> Node {
    return findAncestor(node.rootDeclaration, { (node: Node) -> Bool in
        switch node.kind {
        case .variableDeclaration, .variableDeclarationList, .importSpecifier, .namedImports, .namespaceImport, .importClause:
            return false
        default:
            return true
        }
    }).parent
}

func getAssignmentDeclarationKind(_ node: Node) -> JSDeclarationKind {
    switch node.kind {
    case .binaryExpression:
        let bin = node.asBinaryExpression
        if bin.operatorToken.kind == .equalsToken && isAccessExpression(bin.left) {
            if bin.left.isInJavaScriptFile {
                if isModuleExportsAccessExpression(bin.left) && !isExportsIdentifier(bin.right) {
                    return .moduleExports
                }
                if (isModuleExportsAccessExpression(bin.left.expression) || isExportsIdentifier(bin.left.expression)) && getElementOrPropertyAccessName(bin.left).exists {
                    return .exportsProperty
                }
                if bin.left.expression.kind == .thisKeyword {
                    return .thisProperty
                }
            }
            if bin.left.kind == .propertyAccessExpression && isEntityNameExpressionEx(bin.left.expression, bin.left.isInJavaScriptFile) && bin.left.name.kind == .identifier || bin.left.kind == .elementAccessExpression && isEntityNameExpressionEx(bin.left.expression, bin.left.isInJavaScriptFile) {
                return .property
            }
        }
    case .callExpression:
        if node.isInJavaScriptFile && isBindableObjectDefinePropertyCall(node) {
            let entityName = node.arguments.nodes[0]
            if isExportsIdentifier(entityName) || isModuleExportsAccessExpression(entityName) {
                return .objectDefinePropertyExports
            }
            return .objectDefinePropertyValue
        }
    default:
        break
    }
    return .none
}

func isVariableLike(_ node: Node) -> Bool {
    switch node.kind {
    case .bindingElement, .enumMember, .parameter, .propertyAssignment, .propertyDeclaration, .propertySignature, .shorthandPropertyAssignment, .variableDeclaration:
        return true
    default:
        break
    }
    return false
}

// Of the form: `const x = require("x")` or `const { x } = require("x")` or with `var` or `let`
// The variable must not be exported and must not have a type annotation, even a jsdoc one.
// The initializer must be a call to `require` with a string literal or a string literal-like argument.
func isVariableDeclarationInitializedToRequire(_ node: Node) -> Bool {
    var node = node
    if node.kind == .bindingElement {
        node = node.parent.parent
    }
    return isVariableDeclarationInitializedWithRequireHelper(node, false)
}

/**
 * This function returns true if the this node's root declaration is a parameter.
 * For example, passing a `ParameterDeclaration` will return true, as will passing a
 * binding element that is a child of a `ParameterDeclaration`.
 *
 * If you are looking to test that a `Node` is a `ParameterDeclaration`, use `isParameter`.
 */
func isPartOfParameterDeclaration(_ node: Node) -> Bool {
    return node.rootDeclaration.kind == .parameter
}

func isAutoAccessorPropertyDeclaration(_ node: Node) -> Bool {
    return node.kind == .propertyDeclaration && hasAccessorModifier(node)
}

func hasDecorators(_ node: Node) -> Bool {
    return hasSyntacticModifier(node, .decorator)
}

func nodeCanBeDecorated(_ useLegacyDecorators: Bool, _ node: Node, _ parent: Node, _ grandparent: Node) -> Bool {
    // private names cannot be used with decorators yet
    if useLegacyDecorators && node.name.exists && node.name.kind == .privateIdentifier {
        return false
    }
    switch node.kind {
    case .classDeclaration:
        // class declarations are valid targets
        return true
    case .classExpression:
        // class expressions are valid targets for native decorators
        return !useLegacyDecorators
    case .propertyDeclaration:
        // property declarations are valid if their parent is a class declaration.
        return parent.exists && (useLegacyDecorators && parent.kind == .classDeclaration || !useLegacyDecorators && parent.isClassLike && !hasAbstractModifier(node) && !hasAmbientModifier(node))
    case .getAccessor, .setAccessor, .methodDeclaration:
        // if this method has a body and its parent is a class declaration, this is a valid target.
        return parent.exists && node.body.exists && (useLegacyDecorators && parent.kind == .classDeclaration || !useLegacyDecorators && parent.isClassLike)
    case .parameter:
        // TODO(rbuckton): ParameterDeclaration decorator support for ES decorators must wait until it is standardized
        if !useLegacyDecorators {
            return false
        }
        // if the parameter's parent has a body and its grandparent is a class declaration, this is a valid target.
        return parent.exists && parent.body.exists && (parent.kind == .constructor || parent.kind == .methodDeclaration || parent.kind == .setAccessor) && getThisParameter(parent) != node && grandparent.exists && grandparent.kind == .classDeclaration
    default:
        break
    }
    return false
}

func canHaveDecorators(_ node: Node) -> Bool {
    switch node.kind {
    case .parameter, .propertyDeclaration, .methodDeclaration, .getAccessor, .setAccessor, .classExpression, .classDeclaration:
        return true
    default:
        break
    }
    return false
}

func isTypeOnlyImportOrExportDeclaration(_ node: Node) -> Bool {
    return isTypeOnlyImportDeclaration(node) || isTypeOnlyExportDeclaration(node)
}

func hasModifier(_ node: Node, _ flags: ModifierFlags) -> Bool {
    return node.modifierFlags.has(flags)
}

func isImportOrImportEqualsDeclaration(_ node: Node) -> Bool {
    return node.kind == .importDeclaration || node.kind == .importEqualsDeclaration
}

func isThisParameter(_ node: Node) -> Bool {
    return node.kind == .parameter && node.name.exists && isThisIdentifier(node.name)
}

func walkUpBindingElementsAndPatterns(_ binding: Node) -> Node {
    var node = binding.parent
    while node.parent.kind == .bindingElement {
        node = node.parent.parent
    }
    return node.parent
}

func isLiteralExpression(_ node: Node) -> Bool {
    return isLiteralKind(node.kind)
}

func isConstTypeReference(_ node: Node) -> Bool {
    return node.kind == .typeReference && node.typeArguments.nodes.isEmpty && node.asTypeReferenceNode.typeName.kind == .identifier && node.asTypeReferenceNode.typeName.text == "const"
}

func isBooleanLiteral(_ node: Node) -> Bool {
    return node.kind == .trueKeyword || node.kind == .falseKeyword
}

// Returns true if the node is a CallExpression to the identifier 'require' with
// exactly one argument (of the form 'require("name")').
// This function does not test if the node is in a JavaScript file or not.
func isRequireCall(_ node: Node, _ requireStringLiteralLikeArgument: Bool) -> Bool {
    if !(node.kind == .callExpression) {
        return false
    }
    let call = node.asCallExpression
    if !(call.expression.kind == .identifier) || call.expression.text != "require" {
        return false
    }
    if call.arguments.nodes.count != 1 {
        return false
    }
    return !requireStringLiteralLikeArgument || call.arguments.nodes[0].isStringLiteralLike
}

// Determines if a node is function-like (but is not a signature declaration)
func isFunctionLikeDeclaration(_ node: Node) -> Bool {
    // TODO(rbuckton): Move `node != nil` test to call sites
    return node.exists && isFunctionLikeDeclarationKind(node.kind)
}

// A node is an assignment target if it is on the left hand side of an '=' token, if it is parented by a property
// assignment in an object literal that is an assignment target, or if it is parented by an array literal that is
// an assignment target. Examples include 'a = xxx', '{ p: a } = xxx', '[{ a }] = xxx'.
// (Note that `p` is not a target in the above examples, only `a`.)
func isAssignmentTarget(_ node: Node) -> Bool {
    return getAssignmentTarget(node).exists
}

func isCallOrNewExpression(_ node: Node) -> Bool {
    return node.kind == .callExpression || node.kind == .newExpression
}

func isThisIdentifier(_ node: Node) -> Bool {
    return node.kind == .identifier && node.text == "this"
}

func isPartOfTypeQuery(_ node: Node) -> Bool {
    var node = node
    while node.kind == .qualifiedName || node.kind == .identifier {
        node = node.parent
    }
    return node.kind == .typeQuery
}

func isSourcePhaseImportCall(_ node: Node) -> Bool {
    return node.kind == .callExpression && isImportSourceMetaProperty(node.expression)
}

func isDottedName(_ node: Node) -> Bool {
    switch node.kind {
    case .identifier, .thisKeyword, .superKeyword, .metaProperty:
        return true
    case .propertyAccessExpression, .parenthesizedExpression:
        return isDottedName(node.expression)
    default:
        break
    }
    return false
}

func getInvokedExpression(_ node: Node) -> Node {
    switch node.kind {
    case .taggedTemplateExpression:
        return node.asTaggedTemplateExpression.tag
    case .jsxOpeningElement, .jsxSelfClosingElement:
        return node.tagName
    case .binaryExpression:
        return node.asBinaryExpression.right
    case .jsxOpeningFragment:
        return node
    default:
        return node.expression
    }
}

// Determines whether a node is the outermost `OptionalChain` in an ECMAScript `OptionalExpression`:
//
//  1. For `a?.b.c`, the outermost chain is `a?.b.c` (`c` is the end of the chain starting at `a?.`)
//  2. For `a?.b!`, the outermost chain is `a?.b` (`b` is the end of the chain starting at `a?.`)
//  3. For `(a?.b.c).d`, the outermost chain is `a?.b.c` (`c` is the end of the chain starting at `a?.` since parens end the chain)
//  4. For `a?.b.c?.d`, both `a?.b.c` and `a?.b.c?.d` are outermost (`c` is the end of the chain starting at `a?.`, and `d` is
//     the end of the chain starting at `c?.`)
//  5. For `a?.(b?.c).d`, both `b?.c` and `a?.(b?.c)d` are outermost (`c` is the end of the chain starting at `b`, and `d` is
//     the end of the chain starting at `a?.`)
func isOutermostOptionalChain(_ node: Node) -> Bool {
    let parent = node.parent
    return !parent.isOptionalChain || isOptionalChainRoot(parent) || node != parent.expression  // case 5
}

func isJsxOpeningLikeElement(_ node: Node) -> Bool {
    return node.kind == .jsxOpeningElement || node.kind == .jsxSelfClosingElement
}

func isUnterminatedLiteral(_ node: Node) -> Bool {
    return isLiteralKind(node.kind) && node.tokenFlags.has(.unterminated) || isTemplateLiteralKind(node.kind) && node.templateFlags.has(.unterminated)
}

// IsSuperProperty checks if a node is super.x or super[x].
func isSuperProperty(_ node: Node) -> Bool {
    return (node.kind == .propertyAccessExpression || node.kind == .elementAccessExpression) && node.expression.kind == .superKeyword
}

func isJsxCallLike(_ node: Node) -> Bool {
    switch node.kind {
    case .jsxOpeningElement, .jsxSelfClosingElement, .jsxOpeningFragment:
        return true
    default:
        break
    }
    return false
}

// Determines if a node is a property or element access expression
func isAccessExpression(_ node: Node) -> Bool {
    return node.kind == .propertyAccessExpression || node.kind == .elementAccessExpression
}

// Determines if node is the root expression of an OptionalChain
func isOptionalChainRoot(_ node: Node) -> Bool {
    return node.isOptionalChain && !(node.kind == .nonNullExpression) && getQuestionDotToken(node).exists
}

func isFunctionExpressionOrArrowFunction(_ node: Node) -> Bool {
    return node.kind == .functionExpression || node.kind == .arrowFunction
}

// Gets a value indicating whether a class element is either a static or an instance property declaration with an initializer.
func isInitializedProperty(_ member: Node) -> Bool {
    return member.kind == .propertyDeclaration && member.initializer.exists
}

func classOrConstructorParameterIsDecorated(_ useLegacyDecorators: Bool, _ node: Node) -> Bool {
    if nodeIsDecorated(useLegacyDecorators, node, .none, .none) {
        return true
    }
    let constructor = getFirstConstructorWithBody(node)
    return constructor.exists && childIsDecorated(useLegacyDecorators, constructor, node)
}

func classElementOrClassElementParameterIsDecorated(_ useLegacyDecorators: Bool, _ node: Node, _ parent: Node) -> Bool {
    var parameters: NodeList = .none
    if isAccessor(node) {
        let decls = getAllAccessorDeclarations(parent.members.nodes, node)
        var firstAccessorWithDecorators: Node = .none
        if hasDecorators(decls.firstAccessor) {
            firstAccessorWithDecorators = decls.firstAccessor
        } else if decls.secondAccessor.exists && hasDecorators(decls.secondAccessor) {
            firstAccessorWithDecorators = decls.secondAccessor
        }
        if firstAccessorWithDecorators.isNone || node != firstAccessorWithDecorators {
            return false
        }
        if decls.setAccessor.exists {
            parameters = decls.setAccessor.parameters
        }
    } else if node.kind == .methodDeclaration {
        parameters = node.parameters
    }
    if nodeIsDecorated(useLegacyDecorators, node, parent, .none) {
        return true
    }
    if parameters.exists && !parameters.nodes.isEmpty {
        for parameter in parameters.nodes {
            if isThisParameter(parameter) {
                continue
            }
            if nodeIsDecorated(useLegacyDecorators, parameter, node, parent) {
                return true
            }
        }
    }
    return false
}

// Indicates whether a node is a potential source of an assigned name for a class, function, or arrow function.
func isNamedEvaluationSource(_ node: Node) -> Bool {
    switch node.kind {
    case .propertyAssignment:
        return !isProtoSetter(node.asPropertyAssignment.name)
    case .shorthandPropertyAssignment:
        return node.asShorthandPropertyAssignment.objectAssignmentInitializer.exists
    case .variableDeclaration:
        return node.asVariableDeclaration.name.kind == .identifier && node.initializer.exists
    case .parameter:
        return node.asParameterDeclaration.name.kind == .identifier && node.initializer.exists && node.asParameterDeclaration.dotDotDotToken.isNone
    case .bindingElement:
        return node.asBindingElement.name.kind == .identifier && node.initializer.exists && node.asBindingElement.dotDotDotToken.isNone
    case .propertyDeclaration:
        return node.initializer.exists
    case .binaryExpression:
        switch node.asBinaryExpression.operatorToken.kind {
        case .equalsToken, .ampersandAmpersandEqualsToken, .barBarEqualsToken, .questionQuestionEqualsToken:
            return node.asBinaryExpression.left.kind == .identifier
        default:
            break
        }
    case .exportAssignment:
        return true
    default:
        break
    }
    return false
}

func hasContextSensitiveParameters(_ node: Node) -> Bool {
    // Functions with type parameters are not context sensitive.
    if node.typeParameters.nodes.isNone {
        // Functions with any parameters that lack type annotations are context sensitive.
        if node.parameters.nodes.some({ p in p.type.isNone }) {
            return true
        }
        if !(node.kind == .arrowFunction) {
            // If the first parameter is not an explicit 'this' parameter, then the function has
            // an implicit 'this' parameter which is subject to contextual typing.
            let parameter = node.parameters.nodes.first
            if parameter.isNone || !isThisParameter(parameter) {
                return node.flags.has(.containsThis)
            }
        }
    }
    return false
}

func isImportPhaseMetaProperty(_ node: Node) -> Bool {
    return isImportDeferMetaProperty(node) || isImportSourceMetaProperty(node)
}

func getNewTargetContainer(_ node: Node) -> Node {
    let container = getThisContainer(node, false, false)
    if container.exists {
        switch container.kind {
        case .constructor, .functionDeclaration, .functionExpression:
            return container
        default:
            break
        }
    }
    return .none
}

func isObjectLiteralOrClassExpressionMethodOrAccessor(_ node: Node) -> Bool {
    let kind = node.kind
    return (kind == .methodDeclaration || kind == .getAccessor || kind == .setAccessor) && (node.parent.kind == .objectLiteralExpression || node.parent.kind == .classExpression)
}

func isThisInTypeQuery(_ node: Node) -> Bool {
    var node = node
    if !isThisIdentifier(node) {
        return false
    }
    while node.parent.kind == .qualifiedName && node.parent.asQualifiedName.left == node {
        node = node.parent
    }
    return node.parent.kind == .typeQuery
}

func isPlainJSFile(_ file: SourceFileNode, _ checkJs: Tristate) -> Bool {
    return file.exists && (file.scriptKind == .js || file.scriptKind == .jsx) && file.checkJsDirective == nil && checkJs == .unknown
}

func isJSDocNameReferenceContext(_ node: Node) -> Bool {
    return node.flags.has(.jsDoc) && findAncestor(node, { node in node.kind == .jsDocNameReference || isJSDocLinkLike(node) }).exists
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

func isCallLikeExpression(_ node: Node) -> Bool {
    switch node.kind {
    case .jsxOpeningElement, .jsxSelfClosingElement, .jsxOpeningFragment, .callExpression, .newExpression, .taggedTemplateExpression, .decorator:
        return true
    case .binaryExpression:
        return node.asBinaryExpression.operatorToken.kind == .instanceOfKeyword
    default:
        break
    }
    return false
}

func isQuestionToken(_ node: Node) -> Bool {
    return node.exists && node.kind == .questionToken
}

func getThisContainer(_ node: Node, _ includeArrowFunctions: Bool, _ includeClassComputedPropertyName: Bool) -> Node {
    var node = node
    while true {
        node = node.parent
        if node.isNone {
            fatalError("nil parent in getThisContainer")
        }
        switch node.kind {
        case .computedPropertyName:
            if includeClassComputedPropertyName && node.parent.parent.isClassLike {
                return node
            }
            node = node.parent.parent
        case .decorator:
            if node.parent.kind == .parameter && isClassElement(node.parent.parent) {
                // If the decorator's parent is a ParameterDeclaration, we resolve the this container from
                // the grandparent class declaration.
                node = node.parent.parent
            } else if isClassElement(node.parent) {
                // If the decorator's parent is a class element, we resolve the 'this' container
                // from the parent class declaration.
                node = node.parent
            }
        case .arrowFunction:
            if includeArrowFunctions {
                return node
            }
        case .functionDeclaration, .functionExpression, .moduleDeclaration, .classStaticBlockDeclaration, .propertyDeclaration, .propertySignature, .methodDeclaration, .methodSignature, .constructor, .getAccessor, .setAccessor, .callSignature, .constructSignature, .indexSignature, .enumDeclaration, .sourceFile:
            return node
        default:
            break
        }
    }
}

func getThisParameter(_ signature: Node) -> Node {
    // callback tags do not currently support this parameters
    if !signature.parameters.nodes.isEmpty {
        let thisParameter = signature.parameters.nodes[0]
        if isThisParameter(thisParameter) {
            return thisParameter
        }
    }
    return .none
}

func isAssignmentExpression(_ node: Node, _ excludeCompoundAssignment: Bool) -> Bool {
    if node.kind == .binaryExpression {
        let expr = node.asBinaryExpression
        return (expr.operatorToken.kind == .equalsToken || !excludeCompoundAssignment && expr.operatorToken.kind.isAssignmentOperator) && isLeftHandSideExpression(expr.left)
    }
    return false
}

func isLogicalOrCoalescingBinaryOperator(_ token: Kind) -> Bool {
    return isLogicalBinaryOperator(token) || token == .questionQuestionToken
}

func isLogicalBinaryOperator(_ token: Kind) -> Bool {
    return token == .barBarToken || token == .ampersandAmpersandToken
}

func isCompoundAssignment(_ token: Kind) -> Bool {
    return token >= .firstCompoundAssignment && token <= .lastCompoundAssignment
}

func isObjectLiteralMethod(_ node: Node) -> Bool {
    return node.exists && node.kind == .methodDeclaration && node.parent.kind == .objectLiteralExpression
}

func isInJsonFile(_ node: Node) -> Bool {
    return node.flags.has(.jsonFile)
}

func isConstAssertion(_ node: Node) -> Bool {
    switch node.kind {
    case .asExpression, .typeAssertionExpression:
        return isConstTypeReference(node.type)
    default:
        break
    }
    return false
}

// IsDeprecatedDeclarationWithCachedFlags is the core logic for IsDeprecatedDeclaration,
// parameterized on pre-computed combined flags so the checker can supply cached flags.
func isDeprecatedDeclarationWithCachedFlags(_ declaration: Node, _ combinedFlags: NodeFlags) -> Bool {
    if !combinedFlags.has(.possiblyContainsDeprecatedTag) {
        return false
    }
    // Walk up to find the node that directly has the flag, since JSDoc is
    // attached to that node (e.g. VariableStatement, not VariableDeclaration).
    var n = declaration
    while n.exists {
        if n.flags.has(.possiblyContainsDeprecatedTag) {
            return getJSDocDeprecatedTag(n).exists
        }
        n = n.parent
    }
    return false
}

// GetJSDocDeprecatedTag returns the first @deprecated JSDoc tag for the given node, or nil if none exists.
func getJSDocDeprecatedTag(_ node: Node) -> Node {
    for jsdoc in node.jsDoc(.none) {
        let tags = jsdoc.asJSDoc.tags
        if tags.exists {
            for tag in tags.nodes {
                if tag.kind == .jsDocDeprecatedTag {
                    return tag
                }
            }
        }
    }
    return .none
}

func getExports(_ symbol: Symbol, _ arena: SymbolExtraArena!) -> SymbolTable {
    return tableForAdding(&symbol.exports)
}

func getMembers(_ symbol: Symbol, _ arena: SymbolExtraArena!) -> SymbolTable {
    return tableForAdding(&symbol.members)
}

// Indicates that a symbol is an alias that does not merge with a local declaration.
// OR Is a JSContainer which may merge an alias with a local declaration
func isNonLocalAlias(_ symbol: Symbol, _ excludes: SymbolFlags) -> Bool {
    if symbol.isNone {
        return false
    }
    return symbol.flags & (.alias | excludes) == .alias || symbol.flags.has(.alias) && symbol.flags.has(.assignment)
}

func getExternalModuleImportEqualsDeclarationExpression(_ node: Node) -> Node {
    assert(isExternalModuleImportEqualsDeclaration(node))
    return node.asImportEqualsDeclaration.moduleReference.expression
}

func isRightSideOfQualifiedNameOrPropertyAccess(_ node: Node) -> Bool {
    let parent = node.parent
    switch parent.kind {
    case .qualifiedName:
        return parent.asQualifiedName.right == node
    case .propertyAccessExpression:
        return parent.asPropertyAccessExpression.name == node
    case .metaProperty:
        return parent.asMetaProperty.name == node
    default:
        break
    }
    return false
}

func isImportOrExportSpecifier(_ node: Node) -> Bool {
    return node.kind == .importSpecifier || node.kind == .exportSpecifier
}

func getSourceFileOfModule(_ module: Symbol) -> SourceFileNode {
    var declaration = module.valueDeclaration
    if declaration.isNone {
        declaration = getNonAugmentationDeclaration(module)
    }
    return declaration.sourceFile
}

func isJsonSourceFile(_ file: SourceFileNode) -> Bool {
    return file.scriptKind == .json
}

func canHaveSymbol(_ node: Node) -> Bool {
    switch node.kind {
    case .arrowFunction, .binaryExpression, .bindingElement, .callExpression, .callSignature, .classDeclaration, .classExpression, .classStaticBlockDeclaration, .constructor, .constructorType, .constructSignature, .elementAccessExpression, .enumDeclaration, .enumMember, .exportAssignment, .exportDeclaration, .exportSpecifier, .functionDeclaration, .functionExpression, .functionType, .getAccessor, .importClause, .importEqualsDeclaration, .importSpecifier, .indexSignature, .interfaceDeclaration, .jsTypeAliasDeclaration, .jsxAttribute, .jsxAttributes, .jsxSpreadAttribute, .mappedType, .methodDeclaration, .methodSignature, .moduleDeclaration, .namedTupleMember, .namespaceExport, .namespaceExportDeclaration, .namespaceImport, .newExpression, .noSubstitutionTemplateLiteral, .numericLiteral, .objectLiteralExpression, .parameter, .propertyAccessExpression, .propertyAssignment, .propertyDeclaration, .propertySignature, .setAccessor, .shorthandPropertyAssignment, .sourceFile, .spreadAssignment, .stringLiteral, .typeAliasDeclaration, .typeLiteral, .typeParameter, .variableDeclaration:
        return true
    default:
        break
    }
    return false
}

func isSourcePhaseImport(_ node: Node) -> Bool {
    if node.kind == .importDeclaration {
        let clause = node.asImportDeclaration.importClause
        return clause.exists && clause.asImportClause.phaseModifier == .sourceKeyword
    }
    return isSourcePhaseImportCall(node)
}

func getModuleSpecifierOfBareOrAccessedRequire(_ node: Node) -> Node {
    if isVariableDeclarationInitializedWithRequireHelper(node, false) {
        return node.initializer.arguments.nodes[0]
    }
    if isVariableDeclarationInitializedWithRequireHelper(node, true) {
        let leftmost = getLeftmostAccessExpression(node.initializer)
        if isRequireCall(leftmost, true) {
            return leftmost.arguments.nodes[0]
        }
    }
    return .none
}

func hasResolutionModeOverride(_ node: Node) -> Bool {
    if node.isNone {
        return false
    }
    var attributes: Node = .none
    switch node.kind {
    case .importType:
        attributes = node.asImportTypeNode.attributes
    case .importDeclaration, .jsImportDeclaration:
        attributes = node.asImportDeclaration.attributes
    case .exportDeclaration:
        attributes = node.asExportDeclaration.attributes
    default:
        break
    }
    if attributes.exists {
        let (_, ok) = attributes.getResolutionModeOverride(.none)
        return ok
    }
    return false
}

func isResolutionModeOverrideHost(_ node: Node) -> Bool {
    if node.isNone {
        return false
    }
    switch node.kind {
    case .importType, .exportDeclaration, .importDeclaration, .jsImportDeclaration:
        return true
    default:
        break
    }
    return false
}

func isEmittableImport(_ node: Node) -> Bool {
    switch node.kind {
    case .importDeclaration:
        return node.importClause.exists && !node.importClause.isTypeOnly
    case .exportDeclaration, .importEqualsDeclaration:
        return !node.isTypeOnly
    case .callExpression:
        return isImportCall(node)
    default:
        break
    }
    return false
}

func isPartOfTypeOnlyImportOrExportDeclaration(_ node: Node) -> Bool {
    return findAncestor(node, isTypeOnlyImportOrExportDeclaration).exists
}

func isVariableDeclarationInitializedToBareOrAccessedRequire(_ node: Node) -> Bool {
    return isVariableDeclarationInitializedWithRequireHelper(node, true)
}

func getNamespaceDeclarationNode(_ node: Node) -> Node {
    switch node.kind {
    case .importDeclaration, .jsImportDeclaration:
        let importClause = node.importClause
        if importClause.exists && importClause.asImportClause.namedBindings.exists && importClause.asImportClause.namedBindings.kind == .namespaceImport {
            return importClause.asImportClause.namedBindings
        }
    case .importEqualsDeclaration:
        return node
    case .exportDeclaration:
        let exportClause = node.asExportDeclaration.exportClause
        if exportClause.exists && exportClause.kind == .namespaceExport {
            return exportClause
        }
    default:
        fatalError("Unhandled case in getNamespaceDeclarationNode")
    }
    return .none
}

// Determines if a node contains synthetic positions
func nodeIsSynthesized(_ node: Node) -> Bool {
    return positionIsSynthesized(node.loc.pos) || positionIsSynthesized(node.loc.end)
}

// An alias symbol is created by one of the following declarations:
//
//	import <symbol> = ...
//	const <symbol> = ... (JS only)
//	const { <symbol>, ... } = ... (JS only)
//	import <symbol> from ...
//	import * as <symbol> from ...
//	import { x as <symbol> } from ...
//	export { x as <symbol> } from ...
//	export * as ns <symbol> from ...
//	export = <EntityNameExpression>
//	export default <EntityNameExpression>
//	module.exports = <EntityNameExpression> (JS only)
//	module.exports.<symbol> = <EntityNameExpression> (JS only)
//	exports.<symbol> = <EntityNameExpression> (JS only)
func isAliasSymbolDeclaration(_ node: Node) -> Bool {
    switch node.kind {
    case .importEqualsDeclaration, .namespaceExportDeclaration, .namespaceImport, .namespaceExport, .importSpecifier, .exportSpecifier:
        return true
    case .importClause:
        return node.asImportClause.name.exists
    case .exportAssignment:
        return expressionIsAlias(node.expression)
    case .variableDeclaration, .bindingElement:
        return isVariableDeclarationInitializedToRequire(node)
    case .binaryExpression:
        switch getAssignmentDeclarationKind(node) {
        case .moduleExports, .exportsProperty:
            return expressionIsAlias(node.asBinaryExpression.right)
        default:
            break
        }
    default:
        break
    }
    return false
}

func isJsxTagName(_ node: Node) -> Bool {
    let parent = node.parent
    switch parent.kind {
    case .jsxOpeningElement, .jsxClosingElement, .jsxSelfClosingElement:
        return parent.tagName == node
    default:
        break
    }
    return false
}

// True if `name` is the name of a declaration node
func isDeclarationName(_ name: Node) -> Bool {
    return !(name.kind == .sourceFile) && !isBindingPattern(name) && isDeclaration(name.parent) && name.parent.name == name
}

func isExpressionNode(_ node: Node) -> Bool {
    var node = node
    switch node.kind {
    case .superKeyword, .nullKeyword, .trueKeyword, .falseKeyword, .regularExpressionLiteral, .arrayLiteralExpression, .objectLiteralExpression, .propertyAccessExpression, .elementAccessExpression, .callExpression, .newExpression, .taggedTemplateExpression, .asExpression, .typeAssertionExpression, .satisfiesExpression, .nonNullExpression, .parenthesizedExpression, .functionExpression, .classExpression, .arrowFunction, .voidExpression, .deleteExpression, .typeOfExpression, .prefixUnaryExpression, .postfixUnaryExpression, .binaryExpression, .conditionalExpression, .spreadElement, .templateExpression, .omittedExpression, .jsxElement, .jsxSelfClosingElement, .jsxFragment, .yieldExpression, .awaitExpression:
        return true
    case .metaProperty:
        // `import.<phase>` in `import.<phase>(...)` is not an expression
        return !isImportCall(node.parent) || node.parent.expression != node
    case .expressionWithTypeArguments:
        return !(node.parent.kind == .heritageClause)
    case .qualifiedName:
        while node.parent.kind == .qualifiedName {
            node = node.parent
        }
        return node.parent.kind == .typeQuery || isJSDocLinkLike(node.parent) || node.parent.kind == .jsDocNameReference || isJsxTagName(node)
    case .privateIdentifier:
        return node.parent.kind == .binaryExpression && node.parent.asBinaryExpression.left == node && node.parent.asBinaryExpression.operatorToken.kind == .inKeyword
    case .identifier:
        if node.parent.kind == .typeQuery || isJSDocLinkLike(node.parent) || node.parent.kind == .jsDocNameReference || isJsxTagName(node) {
            return true
        }
        fallthrough
    case .numericLiteral, .bigIntLiteral, .stringLiteral, .noSubstitutionTemplateLiteral, .thisKeyword:
        return isInExpressionContext(node)
    default:
        return false
    }
}

func isCatchClauseVariableDeclarationOrBindingElement(_ declaration: Node) -> Bool {
    let node = declaration.rootDeclaration
    return node.kind == .variableDeclaration && node.parent.kind == .catchClause
}

// GetHeritageClauseElementName returns the expression or type name of a heritage clause element.
func getHeritageClauseElementName(_ node: Node) -> Node {
    if node.kind == .typeReference {
        return node.asTypeReferenceNode.typeName
    }
    return node.asExpressionWithTypeArguments.expression
}

// Determines whether a node is a LeftHandSideExpression based only on its kind.
func isLeftHandSideExpression(_ node: Node) -> Bool {
    return isLeftHandSideExpressionKind(skipPartiallyEmittedExpressions(node).kind)
}

func getRightMostAssignedExpression(_ node: Node) -> Node {
    var node = node
    while isAssignmentExpression(node, false) {
        node = node.asBinaryExpression.right
    }
    return node
}

func isStringOrNumericLiteralLike(_ node: Node) -> Bool {
    return node.isStringLiteralLike || node.kind == .numericLiteral
}

func isTypeNodeKind(_ kind: Kind) -> Bool {
    switch kind {
    case .anyKeyword, .unknownKeyword, .numberKeyword, .bigIntKeyword, .objectKeyword, .booleanKeyword, .stringKeyword, .symbolKeyword, .voidKeyword, .undefinedKeyword, .neverKeyword, .intrinsicKeyword, .jsDocAllType, .jsDocNullableType, .jsDocNonNullableType, .jsDocOptionalType, .jsDocVariadicType:
        return true
    default:
        break
    }
    return kind >= .firstTypeNode && kind <= .lastTypeNode
}

func isCheckJSEnabledForFile(_ sourceFile: SourceFileNode, _ compilerOptions: CompilerOptions!) -> Bool {
    if sourceFile.checkJsDirective != nil {
        return sourceFile.checkJsDirective.enabled
    }
    return compilerOptions.checkJs == .true
}

func getPropertyNameForPropertyNameNode(_ name: Node) -> Text {
    switch name.kind {
    case .identifier, .privateIdentifier, .stringLiteral, .noSubstitutionTemplateLiteral, .numericLiteral, .bigIntLiteral, .jsxNamespacedName:
        return name.text
    case .computedPropertyName:
        let nameExpression = name.expression
        if isStringOrNumericLiteralLike(nameExpression) {
            return nameExpression.text
        }
        if isSignedNumericLiteral(nameExpression) {
            var text = nameExpression.asPrefixUnaryExpression.operand.text
            if nameExpression.asPrefixUnaryExpression.operator == .minusToken {
                text = Text("-") + text
            }
            return text
        }
        return SymbolName.missing
    default:
        break
    }
    fatalError("Unhandled case in getPropertyNameForPropertyNameNode")
}

func isMethodOrAccessor(_ node: Node) -> Bool {
    switch node.kind {
    case .methodDeclaration, .getAccessor, .setAccessor:
        return true
    default:
        break
    }
    return false
}

/**
 * A declaration has a dynamic name if all of the following are true:
 *   1. The declaration has a computed property name.
 *   2. The computed name is *not* expressed as a StringLiteral.
 *   3. The computed name is *not* expressed as a NumericLiteral.
 *   4. The computed name is *not* expressed as a PlusToken or MinusToken
 *      immediately followed by a NumericLiteral.
 */
func hasDynamicName(_ declaration: Node) -> Bool {
    let name = getNameOfDeclaration(declaration)
    return name.exists && isDynamicName(name)
}

// Warning: This has the same semantics as the forEach family of functions in that traversal terminates
// in the event that 'visitor' returns true.
@discardableResult
func forEachReturnStatement(_ body: Node, _ visitor: (Node) -> Bool) -> Bool {
    func traverse(_ node: Node) -> Bool {
        switch node.kind {
        case .returnStatement:
            return visitor(node)
        case .caseBlock, .block, .ifStatement, .doStatement, .whileStatement, .forStatement, .forInStatement, .forOfStatement, .withStatement, .switchStatement, .caseClause, .defaultClause, .labeledStatement, .tryStatement, .catchClause:
            return node.forEachChild(traverse)
        default:
            break
        }
        return false
    }
    return traverse(body)
}

// Walks up the parents of a parenthesized type to find the containing node
func walkUpParenthesizedTypes(_ node: Node) -> Node {
    var node = node
    while node.exists && node.kind == .parenthesizedType {
        node = node.parent
    }
    return node
}

// Determines whether a node is a Statement. Ideally this does not use Parent pointers, but it may use
// them to rule out a Block node that is part of `try` or `catch` or is the Block-like body of a function.
//
// NOTE: ECMA262 would call this either a StatementListItem or ModuleListItem
func isStatement(_ node: Node) -> Bool {
    let kind = node.kind
    return isStatementKindButNotDeclarationKind(kind) || isDeclarationStatementKind(kind) || isBlockStatement(node)
}

func isPartOfTypeNode(_ node: Node) -> Bool {
    let kind = node.kind
    if kind >= .firstTypeNode && kind <= .lastTypeNode {
        return true
    }
    switch node.kind {
    case .anyKeyword, .unknownKeyword, .numberKeyword, .bigIntKeyword, .stringKeyword, .booleanKeyword, .symbolKeyword, .objectKeyword, .undefinedKeyword, .nullKeyword, .neverKeyword:
        return true
    case .voidKeyword:
        return node.parent.kind != .voidExpression
    case .expressionWithTypeArguments:
        return isPartOfTypeExpressionWithTypeArguments(node)
    case .typeParameter:
        return node.parent.kind == .mappedType || node.parent.kind == .inferType
    case .identifier:
        let parent = node.parent
        if parent.kind == .qualifiedName && parent.asQualifiedName.right == node {
            return isPartOfTypeNodeInParent(parent)
        }
        if parent.kind == .propertyAccessExpression && parent.asPropertyAccessExpression.name == node {
            return isPartOfTypeNodeInParent(parent)
        }
        return isPartOfTypeNodeInParent(node)
    case .qualifiedName, .propertyAccessExpression, .thisKeyword:
        return isPartOfTypeNodeInParent(node)
    default:
        break
    }
    return false
}

func isTypeReferenceType(_ node: Node) -> Bool {
    return node.kind == .typeReference || node.kind == .expressionWithTypeArguments
}

func getTextOfPropertyName(_ name: Node) -> Text {
    let (text, _) = tryGetTextOfPropertyName(name)
    return text
}

func isComputedNonLiteralName(_ name: Node) -> Bool {
    return name.kind == .computedPropertyName && !isStringOrNumericLiteralLike(name.expression)
}

func isInfinityOrNaNString(_ name: Text) -> Bool {
    return name == "Infinity" || name == "-Infinity" || name == "NaN"
}

func skipTypeParentheses(_ node: Node) -> Node {
    var node = node
    while node.kind == .parenthesizedType {
        node = node.type
    }
    return node
}

// Determines whether a node is an expression based only on its kind.
func isExpression(_ node: Node) -> Bool {
    return isExpressionKind(skipPartiallyEmittedExpressions(node).kind)
}

func isPropertyName(_ node: Node) -> Bool {
    switch node.kind {
    case .identifier, .privateIdentifier, .stringLiteral, .numericLiteral, .computedPropertyName:
        return true
    default:
        break
    }
    return false
}

func findManyAncestors(_ node: Node, _ callbacks: [(Node) -> Bool]) -> Slice<Node> {
    var node = node
    let ancestors = Slice<Node>(zeros: callbacks.count)
    var found = 0
    while node.exists {
        for (i, callback) in callbacks.enumerated() {
            if ancestors[i].isNone && callback(node) {
                ancestors[i] = node
                found += 1
                if found == callbacks.count {
                    return ancestors
                }
                break
            }
        }
        node = node.parent
    }
    return ancestors
}

func isPropertyAccessOrQualifiedName(_ node: Node) -> Bool {
    return node.kind == .propertyAccessExpression || node.kind == .qualifiedName
}

// TODO: Should we deprecate `IsExternalOrCommonJSModule` in favor of this function?
func isEffectiveExternalModule(_ node: SourceFileNode, _ compilerOptions: CompilerOptions!) -> Bool {
    return node.isExternalModule || (isCommonJSContainingModuleKind(compilerOptions.getEmitModuleKind()) && node.commonJSModuleIndicator.exists)
}

func getFirstConstructorWithBody(_ node: Node) -> Node {
    for member in node.members.nodes {
        if member.kind == .constructor && member.body.isPresent {
            return member
        }
    }
    return .none
}

/**
 * Gets the most likely element type for a TypeNode. This is not an exhaustive test
 * as it assumes a rest argument can only be an array type (either T[], or Array<T>).
 *
 * @param node The type node.
 *
 * @internal
 */
func getRestParameterElementType(_ node: Node) -> Node {
    if node.isNone {
        return node
    }
    if node.kind == .arrayType {
        return node.asArrayTypeNode.elementType
    }
    if node.kind == .typeReference && node.asTypeReferenceNode.typeArguments.exists {
        return node.asTypeReferenceNode.typeArguments.nodes.first
    }
    return .none
}

// Determines whether a node is the expression preceding an optional chain (i.e. `a` in `a?.b`).
func isExpressionOfOptionalChainRoot(_ node: Node) -> Bool {
    return isOptionalChainRoot(node.parent) && node.parent.expression == node
}

func indexOfNode(_ nodes: Slice<Node>, _ node: Node) -> Int {
    let (index, ok) = nodes.binarySearch(node, compareNodePositions)
    if ok {
        return index
    }
    return -1
}

// Does not handle signed numeric names like `a[+0]` - handling those would require handling prefix unary expressions
// throughout late binding handling as well, which is awkward (but ultimately probably doable if there is demand)
func getElementOrPropertyAccessName(_ node: Node) -> Node {
    switch node.kind {
    case .propertyAccessExpression:
        if node.name.kind == .identifier {
            return node.name
        }
        return .none
    case .elementAccessExpression:
        if case let arg = node.asElementAccessExpression.argumentExpression.skippingParentheses, isStringOrNumericLiteralLike(arg) {
            return arg
        }
        return .none
    default:
        break
    }
    fatalError("Unhandled case in GetElementOrPropertyAccessName")
}

func isLiteralComputedPropertyDeclarationName(_ node: Node) -> Bool {
    return isStringOrNumericLiteralLike(node) && node.parent.kind == .computedPropertyName && isDeclaration(node.parent.parent)
}

func isInExpressionContext(_ node: Node) -> Bool {
    let parent = node.parent
    switch parent.kind {
    case .variableDeclaration, .parameter, .propertyDeclaration, .propertySignature, .enumMember, .propertyAssignment, .bindingElement:
        return parent.initializer == node
    case .expressionStatement, .ifStatement, .doStatement, .whileStatement, .returnStatement, .withStatement, .switchStatement, .caseClause, .defaultClause, .throwStatement, .typeAssertionExpression, .asExpression, .templateSpan, .computedPropertyName, .satisfiesExpression:
        return parent.expression == node
    case .forStatement:
        let s = parent.asForStatement
        return s.initializer == node && s.initializer.kind != .variableDeclarationList || s.condition == node || s.incrementor == node
    case .forInStatement, .forOfStatement:
        let s = parent.asForInOrOfStatement
        return s.initializer == node && s.initializer.kind != .variableDeclarationList || s.expression == node
    case .decorator, .jsxExpression, .jsxSpreadAttribute, .spreadAssignment:
        return true
    case .expressionWithTypeArguments:
        return parent.expression == node && !isPartOfTypeNode(parent)
    case .shorthandPropertyAssignment:
        return parent.asShorthandPropertyAssignment.objectAssignmentInitializer == node
    case .functionExpression, .classExpression:
        // The name of a function or class expression is a declaration name, not an expression.
        return parent.name != node
    default:
        return isExpressionNode(parent)
    }
}

// Like 'isDeclarationName', but returns true for LHS of `import { x as y }` or `export { x as y }`.
func isDeclarationNameOrImportPropertyName(_ name: Node) -> Bool {
    switch name.parent.kind {
    case .importSpecifier, .exportSpecifier:
        return name.kind == .identifier || name.kind == .stringLiteral
    default:
        return isDeclarationName(name)
    }
}

func isExternalModuleImportEqualsDeclaration(_ node: Node) -> Bool {
    return node.kind == .importEqualsDeclaration && node.asImportEqualsDeclaration.moduleReference.kind == .externalModuleReference
}

func isBindableObjectDefinePropertyCall(_ node: Node) -> Bool {
    if case let args = node.arguments.nodes, args.count == 3 {
        if case let expr = node.expression, expr.kind == .propertyAccessExpression, expr.expression.kind == .identifier, expr.expression.text == "Object", expr.name.text == "defineProperty", isStringOrNumericLiteralLike(args[1]), isBindableStaticNameExpression(args[0], true) {
            return true
        }
    }
    return false
}

// Returns a token if position is in [start-of-leading-trivia, end), includes JSDoc only if requested
func getNodeAtPosition(_ file: SourceFileNode, _ position: Int, _ includeJSDoc: Bool) -> Node {
    var current = file
    while true {
        var child: Node = .none
        if includeJSDoc {
            for jsdoc in current.jsDoc(file) {
                if nodeContainsPosition(jsdoc, position) {
                    child = jsdoc
                    break
                }
            }
        }
        if child.isNone {
            current.forEachChild({ (node: Node) -> Bool in
                if nodeContainsPosition(node, position) {
                    child = node
                    return true
                }
                return false
            })
        }
        if child.isNone || child.kind == .metaProperty {
            return current
        }
        current = child
    }
}

func isNameOfHeritageClauseTypeReference(_ node: Node) -> Bool {
    var node = node
    while node.parent.kind == .qualifiedName {
        node = node.parent
    }
    return node.parent.kind == .typeReference && node.parent.asTypeReferenceNode.typeName == node && node.parent.parent.kind == .heritageClause
}

func isClassOrInterfaceLike(_ node: Node) -> Bool {
    return node.kind == .classDeclaration || node.kind == .classExpression || node.kind == .interfaceDeclaration
}

func isExpressionWithTypeArgumentsInClassExtendsClause(_ node: Node) -> Bool {
    return tryGetClassExtendingExpressionWithTypeArguments(node).exists
}

func tryGetClassImplementingOrExtendingHeritageClauseElement(_ node: Node) -> (Node, Bool) {
    var `class`: Node = .none
    var isImplements: Bool = false
    if (node.kind == .expressionWithTypeArguments || node.kind == .typeReference) && node.parent.kind == .heritageClause && node.parent.parent.isClassLike {
        return (node.parent.parent, node.parent.asHeritageClause.token == .implementsKeyword)
    }
    return (.none, false)
}

func isTypeDeclarationName(_ name: Node) -> Bool {
    return name.kind == .identifier && isTypeDeclaration(name.parent) && getNameOfDeclaration(name.parent) == name
}

func isDeclaration(_ node: Node) -> Bool {
    if node.kind == .typeParameter {
        return node.parent.exists
    }
    return isDeclarationNode(node)
}

// If the given node is part of a subtree of JSDoc nodes that have been cloned into a reparsed construct,
// return the corresponding reparsed clone in the subtree. Otherwise, just return the node.
func getReparsedNodeForNode(_ node: Node) -> Node {
    if node.exists && node.flags.has(.jsDoc) && !node.flags.has(.reparsed) {
        if case let file = node.sourceFile, file.exists, !file.reparsedClones.isEmpty {
            var (pos, found) = file.reparsedClones.binarySearch(node, compareNodePositions)
            if !found && pos > 0 {
                pos -= 1
            }
            let candidate = file.reparsedClones[pos]
            if node.loc.containedBy(candidate.loc) {
                if case let reparsed = findCloneInNode(candidate, node), reparsed.exists {
                    return reparsed
                }
            }
        }
    }
    return node
}

// Gets whether a bound `VariableDeclaration` or `VariableDeclarationList` is part of a `const`, `using` or `await using` declaration.
func isVarConstLike(_ node: Node) -> Bool {
    switch node.combinedFlags & .blockScoped {
    case .const, .using, .awaitUsing:
        return true
    default:
        break
    }
    return false
}

func isPushOrUnshiftIdentifier(_ node: Node) -> Bool {
    let text = node.text
    return text == "push" || text == "unshift"
}

func tryGetTextOfPropertyName(_ name: Node) -> (Text, Bool) {
    switch name.kind {
    case .identifier, .privateIdentifier, .stringLiteral, .numericLiteral, .bigIntLiteral, .noSubstitutionTemplateLiteral:
        return (name.text, true)
    case .computedPropertyName:
        if isStringOrNumericLiteralLike(name.expression) {
            return (name.expression.text, true)
        }
    case .jsxNamespacedName:
        return (name.asJsxNamespacedName.namespace.text + Text(":") + name.name.text, true)
    default:
        break
    }
    return (Text.none, false)
}

func isFunctionOrSourceFile(_ node: Node) -> Bool {
    return node.isFunctionLike || node.kind == .sourceFile
}

func isTypeNode(_ node: Node) -> Bool {
    return isTypeNodeKind(node.kind)
}

func modifierToFlag(_ token: Kind) -> ModifierFlags {
    switch token {
    case .staticKeyword:
        return .static
    case .publicKeyword:
        return .public
    case .protectedKeyword:
        return .protected
    case .privateKeyword:
        return .private
    case .abstractKeyword:
        return .abstract
    case .accessorKeyword:
        return .accessor
    case .exportKeyword:
        return .export
    case .declareKeyword:
        return .ambient
    case .constKeyword:
        return .const
    case .defaultKeyword:
        return .default
    case .asyncKeyword:
        return .async
    case .readonlyKeyword:
        return .readonly
    case .overrideKeyword:
        return .override
    case .inKeyword:
        return .in
    case .outKeyword:
        return .out
    case .decorator:
        return .decorator
    default:
        break
    }
    return .none
}

func getAllAccessorDeclarationsForDeclaration(_ accessor: Node, _ declarationsOfSymbol: Slice<Node>) -> AllAccessorDeclarations {
    var otherKind: Kind = .unknown
    if accessor.kind == .setAccessor {
        otherKind = .getAccessor
    } else if accessor.kind == .getAccessor {
        otherKind = .setAccessor
    } else {
        fatalError("\(format(Text("Unexpected node kind %q"), accessor.kind))")
    }
    // otherAccessor := GetDeclarationOfKind(c.getSymbolOfDeclaration(accessor), otherKind)
    var otherAccessor: Node = .none
    for d in declarationsOfSymbol {
        if d.kind == otherKind {
            otherAccessor = d
            break
        }
    }
    var firstAccessor: Node = .none
    var secondAccessor: Node = .none
    if otherAccessor.exists && (otherAccessor.pos < accessor.pos) {
        firstAccessor = otherAccessor
        secondAccessor = accessor
    } else {
        firstAccessor = accessor
        secondAccessor = otherAccessor
    }
    var setAccessor: SetAccessorDeclaration = .none
    var getAccessor: GetAccessorDeclaration = .none
    if accessor.kind == .setAccessor {
        setAccessor = accessor.asSetAccessorDeclaration
        if otherAccessor.exists {
            getAccessor = otherAccessor.asGetAccessorDeclaration
        }
    } else {
        getAccessor = accessor.asGetAccessorDeclaration
        if otherAccessor.exists {
            setAccessor = otherAccessor.asSetAccessorDeclaration
        }
    }
    return AllAccessorDeclarations.make(firstAccessor: firstAccessor, secondAccessor: secondAccessor, setAccessor: setAccessor, getAccessor: getAccessor)
}

func isModifier(_ node: Node) -> Bool {
    return node.kind.isModifier
}

func canHaveIllegalDecorators(_ node: Node) -> Bool {
    switch node.kind {
    case .propertyAssignment, .shorthandPropertyAssignment, .functionDeclaration, .constructor, .indexSignature, .classStaticBlockDeclaration, .missingDeclaration, .variableStatement, .interfaceDeclaration, .typeAliasDeclaration, .enumDeclaration, .moduleDeclaration, .importEqualsDeclaration, .importDeclaration, .jsImportDeclaration, .namespaceExportDeclaration, .exportDeclaration, .exportAssignment:
        return true
    default:
        break
    }
    return false
}

func canHaveIllegalModifiers(_ node: Node) -> Bool {
    switch node.kind {
    case .classStaticBlockDeclaration, .propertyAssignment, .shorthandPropertyAssignment, .missingDeclaration, .namespaceExportDeclaration:
        return true
    default:
        break
    }
    return false
}

func canHaveModifiers(_ node: Node) -> Bool {
    switch node.kind {
    case .typeParameter, .parameter, .propertySignature, .propertyDeclaration, .methodSignature, .methodDeclaration, .constructor, .getAccessor, .setAccessor, .indexSignature, .constructorType, .functionExpression, .arrowFunction, .classExpression, .variableStatement, .functionDeclaration, .classDeclaration, .interfaceDeclaration, .typeAliasDeclaration, .enumDeclaration, .moduleDeclaration, .importEqualsDeclaration, .importDeclaration, .jsImportDeclaration, .exportAssignment, .exportDeclaration:
        return true
    default:
        break
    }
    return false
}

func isCommaSequence(_ node: Node) -> Bool {
    return isCommaExpression(node)
}

func isInTopLevelContext(_ node: Node) -> Bool {
    var node = node
    // The name of a class or function declaration is a BindingIdentifier in its surrounding scope.
    if node.kind == .identifier {
        let parent = node.parent
        if (parent.kind == .classDeclaration || parent.kind == .functionDeclaration) && parent.name == node {
            node = parent
        }
    }
    let container = getThisContainer(node, true, false)
    return container.kind == .sourceFile
}

func isDynamicName(_ name: Node) -> Bool {
    var expr: Node = .none
    switch name.kind {
    case .computedPropertyName:
        expr = name.expression
    case .elementAccessExpression:
        expr = name.asElementAccessExpression.argumentExpression.skippingParentheses
    default:
        return false
    }
    return !isStringOrNumericLiteralLike(expr) && !isSignedNumericLiteral(expr)
}

func isFunctionLikeOrClassStaticBlockDeclaration(_ node: Node) -> Bool {
    return node.exists && (node.isFunctionLike || node.kind == .classStaticBlockDeclaration)
}

func isIterationStatement(_ node: Node, _ lookInLabeledStatements: Bool) -> Bool {
    switch node.kind {
    case .forStatement, .forInStatement, .forOfStatement, .doStatement, .whileStatement:
        return true
    case .labeledStatement:
        return lookInLabeledStatements && isIterationStatement(node.statement, lookInLabeledStatements)
    default:
        break
    }
    return false
}

func isImportDeferMetaProperty(_ node: Node) -> Bool {
    return isImportMetaProperty(node, Text("defer"))
}

func isImportSourceMetaProperty(_ node: Node) -> Bool {
    return isImportMetaProperty(node, Text("source"))
}

// Finds the declaration that owns the JSDoc for a function-like node.
// Keep these hosts aligned with JSDoc parameter reparsing so unmatched @param diagnostics use the same attachment rules.
// Keep in sync with getNextJSDocCommentLocation in the API's src/ast/jsdoc.ts
func getNextJSDocCommentLocation(_ node: Node) -> Node {
    if case let parent = node.parent, parent.exists {
        switch parent.kind {
        case .propertyAssignment, .exportAssignment, .propertyDeclaration, .variableDeclaration, .satisfiesExpression, .returnStatement, .variableStatement, .expressionStatement:
            return parent
        case .variableDeclarationList:
            if parent.asVariableDeclarationList.declarations.nodes[0] == node {
                return parent
            }
        default:
            break
        }
    }
    return .none
}

func getPragmaFromSourceFile(_ file: SourceFileNode, _ name: Text) -> Pragma! {
    var result: Pragma!
    if file.exists {
        for i in 0..<file.pragmas.count {
            if file.pragmas[i].name == name {
                result = file.pragmas[i]  // Last one wins
            }
        }
    }
    return result
}

func isJsxAttributeLike(_ node: Node) -> Bool {
    return node.kind == .jsxAttribute || node.kind == .jsxSpreadAttribute
}

func getSemanticJsxChildren(_ children: Slice<Node>) -> Slice<Node> {
    return children.filtered({ (i: Node) -> Bool in
        switch i.kind {
        case .jsxExpression:
            return i.expression.exists
        case .jsxText:
            return !i.asJsxText.containsOnlyTriviaWhiteSpaces
        default:
            return true
        }
    })
}

func isObjectLiteralElement(_ node: Node) -> Bool {
    switch node.kind {
    case .propertyAssignment, .shorthandPropertyAssignment, .spreadAssignment, .methodDeclaration, .getAccessor, .setAccessor:
        return true
    default:
        break
    }
    return false
}

// Returns the BinaryExpression, PrefixUnaryExpression, PostfixUnaryExpression, or ForInOrOfStatement that references
// the given node as an assignment target
func getAssignmentTarget(_ node: Node) -> Node {
    var node = node
    while true {
        let parent = node.parent
        switch parent.kind {
        case .binaryExpression:
            if parent.asBinaryExpression.operatorToken.kind.isAssignmentOperator && parent.asBinaryExpression.left == node {
                return parent
            }
            return .none
        case .prefixUnaryExpression:
            if parent.asPrefixUnaryExpression.operator == .plusPlusToken || parent.asPrefixUnaryExpression.operator == .minusMinusToken {
                return parent
            }
            return .none
        case .postfixUnaryExpression:
            if parent.asPostfixUnaryExpression.operator == .plusPlusToken || parent.asPostfixUnaryExpression.operator == .minusMinusToken {
                return parent
            }
            return .none
        case .forInStatement, .forOfStatement:
            if parent.initializer == node {
                return parent
            }
            return .none
        case .parenthesizedExpression, .arrayLiteralExpression, .spreadElement, .nonNullExpression:
            node = parent
        case .spreadAssignment:
            node = parent.parent
        case .shorthandPropertyAssignment:
            if parent.asShorthandPropertyAssignment.name != node {
                return .none
            }
            node = parent.parent
        case .propertyAssignment:
            if parent.asPropertyAssignment.name == node {
                return .none
            }
            node = parent.parent
        default:
            return .none
        }
    }
}

func entityNameToString(_ name: Node, _ getTextOfNode: ((Node) -> Text)?) -> Text {
    switch name.kind {
    case .thisKeyword:
        return Text("this")
    case .identifier, .privateIdentifier:
        if nodeIsSynthesized(name) || getTextOfNode == nil {
            return name.text
        }
        return getTextOfNode!(name)
    case .qualifiedName:
        return entityNameToString(name.asQualifiedName.left, getTextOfNode) + Text(".") + entityNameToString(name.asQualifiedName.right, getTextOfNode)
    case .propertyAccessExpression:
        return entityNameToString(name.expression, getTextOfNode) + Text(".") + entityNameToString(name.asPropertyAccessExpression.name, getTextOfNode)
    case .jsxNamespacedName:
        return entityNameToString(name.asJsxNamespacedName.namespace, getTextOfNode) + Text(":") + entityNameToString(name.asJsxNamespacedName.name, getTextOfNode)
    default:
        break
    }
    fatalError("Unhandled case in EntityNameToString")
}

func hasQuestionToken(_ node: Node) -> Bool {
    return isQuestionToken(node.questionToken)
}

// Gets whether a bound `VariableDeclaration` or `VariableDeclarationList` is part of a `const` declaration.
func isVarConst(_ node: Node) -> Bool {
    return node.combinedFlags & .blockScoped == .const
}

func isBindableStaticNameExpression(_ node: Node, _ excludeThisKeyword: Bool) -> Bool {
    return isEntityNameExpression(node) || isBindableStaticAccessExpression(node, excludeThisKeyword)
}

func isPrototypeAccess(_ node: Node) -> Bool {
    if isBindableStaticAccessExpression(node, false) {
        if case let name = getElementOrPropertyAccessName(node), name.exists {
            return name.text == "prototype"
        }
    }
    return false
}

func isBindableStaticAccessExpression(_ node: Node, _ excludeThisKeyword: Bool) -> Bool {
    return node.kind == .propertyAccessExpression && (!excludeThisKeyword && node.expression.kind == .thisKeyword || node.name.kind == .identifier && isBindableStaticNameExpression(node.expression, true)) || isBindableStaticElementAccessExpression(node, excludeThisKeyword)
}

func isExpandoPropertyDeclaration(_ node: Node) -> Bool {
    return node.exists && node.kind == .binaryExpression
}

// Determines whether node is an "outer expression" of the provided kinds
func isOuterExpression(_ node: Node, _ kinds: OuterExpressionKinds) -> Bool {
    switch node.kind {
    case .parenthesizedExpression:
        return kinds.has(.parentheses) && !(kinds.has(.excludeJSDocTypeAssertion) && isJSDocTypeAssertion(node))
    case .typeAssertionExpression, .asExpression:
        return kinds.has(.typeAssertions)
    case .satisfiesExpression:
        return kinds.has(.expressionsWithTypeArguments | .satisfies)
    case .expressionWithTypeArguments:
        return kinds.has(.expressionsWithTypeArguments)
    case .nonNullExpression:
        return kinds.has(.nonNullAssertions)
    case .partiallyEmittedExpression:
        return kinds.has(.partiallyEmittedExpressions)
    case .binaryExpression:
        switch node.asBinaryExpression.operatorToken.kind {
        case .equalsToken:
            return kinds.has(.assignments)
        case .commaToken:
            return kinds.has(.comma)
        default:
            break
        }
    default:
        break
    }
    return false
}

func isModuleOrEnumDeclaration(_ node: Node) -> Bool {
    return node.kind == .moduleDeclaration || node.kind == .enumDeclaration
}

// Ambient module symbols are either of the form `"modulename"` or `InternalSymbolNamePrefix + "\"modulename\"pattern@nodeId"`;
// see `getDeclarationName`.
func tryGetAmbientModuleNameFromSymbolName(_ s: Text) -> (Text, Bool) {
    if s.hasPrefix(Text("\"")) && s.hasSuffix(Text("\"")) {
        return (s.slice(1, s.count - 1), true)
    }
    let patternPrefix = SymbolName.prefix + Text("\"")
    let (rest, ok) = strings_CutPrefix(s, patternPrefix)
    if !ok {
        return (Text.none, false)
    }
    let markerIndex = rest.lastIndex(of: Text("\"pattern@"))
    if markerIndex < 1 {
        return (Text.none, false)
    }
    return (rest.prefix(markerIndex), true)
}

func isIdentifierInNonEmittingHeritageClause(_ node: Node) -> Bool {
    if !(node.kind == .identifier) {
        return false
    }
    var parent = node.parent
    while parent.kind == .propertyAccessExpression || parent.kind == .expressionWithTypeArguments {
        parent = parent.parent
    }
    return parent.kind == .heritageClause && (parent.asHeritageClause.token == .implementsKeyword || parent.parent.kind == .interfaceDeclaration)
}

func isPartOfPossiblyValidTypeOrAbstractComputedPropertyName(_ node: Node) -> Bool {
    var node = node
    while nodeKindIs(node, .of(.identifier, .propertyAccessExpression)) {
        node = node.parent
    }
    if node.kind != .computedPropertyName {
        return false
    }
    if hasSyntacticModifier(node.parent, .abstract) {
        return true
    }
    return nodeKindIs(node.parent.parent, .of(.interfaceDeclaration, .typeLiteral))
}

func isShorthandPropertyNameUseSite(_ useSite: Node) -> Bool {
    return useSite.kind == .identifier && useSite.parent.kind == .shorthandPropertyAssignment && useSite.parent.asShorthandPropertyAssignment.name == useSite
}

func getAssignedName(_ node: Node) -> Node {
    let parent = node.parent
    if parent.exists {
        switch parent.kind {
        case .propertyAssignment:
            return parent.asPropertyAssignment.name
        case .bindingElement:
            return parent.asBindingElement.name
        case .binaryExpression:
            if node == parent.asBinaryExpression.right {
                let left = parent.asBinaryExpression.left
                switch left.kind {
                case .identifier:
                    return left
                case .propertyAccessExpression:
                    return left.asPropertyAccessExpression.name
                case .elementAccessExpression:
                    let arg = left.asElementAccessExpression.argumentExpression.skippingParentheses
                    if isStringOrNumericLiteralLike(arg) {
                        return arg
                    }
                default:
                    break
                }
            }
        case .variableDeclaration:
            let name = parent.asVariableDeclaration.name
            if name.kind == .identifier {
                return name
            }
        default:
            break
        }
    }
    return .none
}

func getNonAssignedNameOfDeclaration(_ declaration: Node) -> Node {
    // !!!
    switch declaration.kind {
    case .binaryExpression, .callExpression:
        switch getAssignmentDeclarationKind(declaration) {
        case .property, .thisProperty, .exportsProperty:
            let left = declaration.asBinaryExpression.left
            if case let name = getElementOrPropertyAccessName(left), name.exists {
                return name
            }
            return left
        case .objectDefinePropertyValue, .objectDefinePropertyExports:
            return declaration.arguments.nodes[1]
        default:
            break
        }
        return .none
    case .exportAssignment:
        let expr = declaration.expression
        if expr.kind == .identifier {
            return expr
        }
        return .none
    default:
        break
    }
    return declaration.name
}

func isBlockScope(_ node: Node, _ parentNode: Node) -> Bool {
    switch node.kind {
    case .sourceFile, .caseBlock, .catchClause, .moduleDeclaration, .forStatement, .forInStatement, .forOfStatement, .constructor, .methodDeclaration, .getAccessor, .setAccessor, .functionDeclaration, .functionExpression, .arrowFunction, .propertyDeclaration, .classStaticBlockDeclaration:
        return true
    case .block:
        // function block is not considered block-scope container
        // see comment in binder.ts: bind(...), case for SyntaxKind.Block
        return !isFunctionLikeOrClassStaticBlockDeclaration(parentNode)
    default:
        break
    }
    return false
}

// GetJSDocHost returns the declaration that the JSDoc comment containing the given node is attached to.
func getJSDocHost(_ node: Node) -> Node {
    let jsDoc = getJSDocRoot(node)
    if jsDoc.isNone {
        return .none
    }
    return jsDoc.parent
}

func getHeritageElements(_ node: Node, _ kind: Kind) -> Slice<Node> {
    let clause = getHeritageClause(node, kind)
    if clause.exists {
        return clause.asHeritageClause.types.nodes
    }
    return .none
}

func isModuleIdentifier(_ node: Node) -> Bool {
    return node.kind == .identifier && node.text == "module"
}

func isEntityNameExpressionEx(_ node: Node, _ allowJS: Bool) -> Bool {
    return node.kind == .identifier || isPropertyAccessEntityNameExpression(node, allowJS) || allowJS && (node.kind == .thisKeyword || isElementAccessEntityNameExpression(node, allowJS))
}

func isModuleAugmentationExternal(_ node: Node) -> Bool {
    // external module augmentation is a ambient module declaration that is either:
    // - defined in the top level scope and source file is an external module
    // - defined inside ambient module declaration located in the top level scope and source file not an external module
    switch node.parent.kind {
    case .sourceFile:
        return node.parent.asSourceFile.isExternalModule
    case .moduleBlock:
        let grandParent = node.parent.parent
        return isAmbientModule(grandParent) && grandParent.parent.kind == .sourceFile && !grandParent.parent.asSourceFile.isExternalModule
    default:
        break
    }
    return false
}

func getModuleInstanceState(_ node: Node, _ ancestors: Slice<Node>, _ visited: Map<Int, ModuleInstanceState>) -> ModuleInstanceState {
    let module = node.asModuleDeclaration
    if module.body.exists {
        return getModuleInstanceStateCached(module.body, pushAncestor(ancestors, node), visited)
    } else {
        return .instantiated
    }
}

func getImportTypeNodeLiteral(_ node: Node) -> Node {
    if node.kind == .importType {
        let importTypeNode = node.asImportTypeNode
        if importTypeNode.argument.kind == .literalType {
            let literalTypeNode = importTypeNode.argument.asLiteralTypeNode
            if literalTypeNode.literal.kind == .stringLiteral {
                return literalTypeNode.literal
            }
        }
    }
    return .none
}

func isExportsIdentifier(_ node: Node) -> Bool {
    return node.kind == .identifier && node.text == "exports"
}

func isVariableDeclarationInitializedWithRequireHelper(_ node: Node, _ allowAccessedRequire: Bool) -> Bool {
    if !node.isInJavaScriptFile {
        return false
    }
    if node.kind != .variableDeclaration {
        return false
    }
    var initializer = node.initializer
    if initializer.isNone {
        return false
    }
    if allowAccessedRequire {
        initializer = getLeftmostAccessExpression(initializer)
    }
    return !node.parent.parent.modifierFlags.has(.export) && node.type.isNone && isRequireCall(initializer, true)
}

func isTypeOnlyExportDeclaration(_ node: Node) -> Bool {
    switch node.kind {
    case .exportSpecifier:
        return node.isTypeOnly || node.parent.parent.isTypeOnly
    case .exportDeclaration:
        let d = node.asExportDeclaration
        return d.isTypeOnly && d.moduleSpecifier.exists && d.exportClause.isNone
    case .namespaceExport:
        return node.parent.isTypeOnly
    default:
        break
    }
    return false
}

func isFunctionLikeDeclarationKind(_ kind: Kind) -> Bool {
    switch kind {
    case .functionDeclaration, .methodDeclaration, .constructor, .getAccessor, .setAccessor, .functionExpression, .arrowFunction:
        return true
    default:
        break
    }
    return false
}

func isTemplateLiteralKind(_ kind: Kind) -> Bool {
    return Kind.firstTemplateToken <= kind && kind <= .lastTemplateToken
}

func getQuestionDotToken(_ node: Node) -> Node {
    return node.questionDotToken
}

func childIsDecorated(_ useLegacyDecorators: Bool, _ node: Node, _ parent: Node) -> Bool {
    switch node.kind {
    case .classDeclaration, .classExpression:
        return node.members.nodes.some({ m in nodeOrChildIsDecorated(useLegacyDecorators, m, node, parent) })
    case .methodDeclaration, .setAccessor, .constructor:
        return node.parameters.nodes.some({ p in nodeIsDecorated(useLegacyDecorators, p, node, parent) })
    default:
        return false
    }
}

func nodeIsDecorated(_ useLegacyDecorators: Bool, _ node: Node, _ parent: Node, _ grandparent: Node) -> Bool {
    return hasDecorators(node) && nodeCanBeDecorated(useLegacyDecorators, node, parent, grandparent)
}

func getAllAccessorDeclarations(_ parentDeclarations: Slice<Node>, _ accessor: Node) -> AllAccessorDeclarations {
    if hasDynamicName(accessor) {
        // dynamic names can only be match up via checker symbol lookup, just return an object with just this accessor
        return getAllAccessorDeclarationsForDeclaration(accessor, .of(accessor))
    }
    let accessorName = getPropertyNameForPropertyNameNode(accessor.name)
    let accessorStatic = isStatic(accessor)
    var matches: Slice<Node> = .none
    for member in parentDeclarations {
        if !isAccessor(member) || isStatic(member) != accessorStatic {
            continue
        }
        let memberName = getPropertyNameForPropertyNameNode(member.name)
        if memberName == accessorName {
            matches.append(member)
        }
    }
    return getAllAccessorDeclarationsForDeclaration(accessor, matches)
}

// Indicates whether a property name is the special `__proto__` property.
// Per the ECMA-262 spec, this only matters for property assignments whose name is
// the Identifier `__proto__`, or the string literal `"__proto__"`, but not for
// computed property names.
func isProtoSetter(_ node: Node) -> Bool {
    return (node.kind == .identifier || node.kind == .stringLiteral) && node.text == "__proto__"
}

func isJSDocLinkLike(_ node: Node) -> Bool {
    return nodeKindIs(node, .of(.jsDocLink, .jsDocLinkCode, .jsDocLinkPlain))
}

func getNonAugmentationDeclaration(_ symbol: Symbol) -> Node {
    return symbol.declarationList.find({ d in !isExternalModuleAugmentation(d) && !isGlobalScopeAugmentation(d) })
}

func getLeftmostAccessExpression(_ expr: Node) -> Node {
    var expr = expr
    while isAccessExpression(expr) {
        expr = expr.expression
    }
    return expr
}

// Determines whether a position is synthetic
func positionIsSynthesized(_ pos: Int) -> Bool {
    return pos < 0
}

func expressionIsAlias(_ node: Node) -> Bool {
    return isEntityNameExpression(node) || node.kind == .classExpression
}

func isLeftHandSideExpressionKind(_ kind: Kind) -> Bool {
    switch kind {
    case .propertyAccessExpression, .elementAccessExpression, .newExpression, .callExpression, .jsxElement, .jsxSelfClosingElement, .jsxFragment, .taggedTemplateExpression, .arrayLiteralExpression, .parenthesizedExpression, .objectLiteralExpression, .classExpression, .functionExpression, .identifier, .privateIdentifier, .regularExpressionLiteral, .numericLiteral, .bigIntLiteral, .stringLiteral, .noSubstitutionTemplateLiteral, .templateExpression, .falseKeyword, .nullKeyword, .thisKeyword, .trueKeyword, .superKeyword, .nonNullExpression, .expressionWithTypeArguments, .metaProperty, .importKeyword:
        return true
    default:
        break
    }
    return false
}

func skipPartiallyEmittedExpressions(_ node: Node) -> Node {
    return skipOuterExpressions(node, .partiallyEmittedExpressions)
}

func isSignedNumericLiteral(_ node: Node) -> Bool {
    if node.kind == .prefixUnaryExpression {
        let node = node.asPrefixUnaryExpression
        return (node.operator == .plusToken || node.operator == .minusToken) && node.operand.kind == .numericLiteral
    }
    return false
}

func isDeclarationStatementKind(_ kind: Kind) -> Bool {
    switch kind {
    case .functionDeclaration, .missingDeclaration, .classDeclaration, .interfaceDeclaration, .typeAliasDeclaration, .jsTypeAliasDeclaration, .enumDeclaration, .moduleDeclaration, .importDeclaration, .jsImportDeclaration, .importEqualsDeclaration, .exportDeclaration, .exportAssignment, .namespaceExportDeclaration:
        return true
    default:
        break
    }
    return false
}

func isStatementKindButNotDeclarationKind(_ kind: Kind) -> Bool {
    switch kind {
    case .breakStatement, .continueStatement, .debuggerStatement, .doStatement, .expressionStatement, .emptyStatement, .forInStatement, .forOfStatement, .forStatement, .ifStatement, .labeledStatement, .returnStatement, .switchStatement, .throwStatement, .tryStatement, .variableStatement, .whileStatement, .withStatement, .notEmittedStatement:
        return true
    default:
        break
    }
    return false
}

// Determines whether a node is a BlockStatement. If parents are available, this ensures the Block is
// not part of a `try` statement, `catch` clause, or the Block-like body of a function
func isBlockStatement(_ node: Node) -> Bool {
    if node.kind != .block {
        return false
    }
    if node.parent.exists && (node.parent.kind == .tryStatement || node.parent.kind == .catchClause) {
        return false
    }
    return !isFunctionBlock(node)
}

func isPartOfTypeExpressionWithTypeArguments(_ node: Node) -> Bool {
    let parent = node.parent
    return parent.kind == .heritageClause && (!parent.parent.isClassLike || parent.asHeritageClause.token == .implementsKeyword)
}

func isPartOfTypeNodeInParent(_ node: Node) -> Bool {
    let parent = node.parent
    if parent.kind == .typeQuery {
        return false
    }
    if parent.kind == .importType {
        return !parent.asImportTypeNode.isTypeOf
    }
    // Do not recursively call isPartOfTypeNode on the parent. In the example:
    //
    //     let a: A.B.C;
    //
    // Calling isPartOfTypeNode would consider the qualified name A.B a type node.
    // Only C and A.B.C are type nodes.
    if parent.kind >= .firstTypeNode && parent.kind <= .lastTypeNode {
        return true
    }
    switch parent.kind {
    case .expressionWithTypeArguments:
        return isPartOfTypeExpressionWithTypeArguments(parent)
    case .typeParameter:
        return node == parent.asTypeParameterDeclaration.constraint
    case .variableDeclaration, .parameter, .propertyDeclaration, .propertySignature, .functionDeclaration, .functionExpression, .arrowFunction, .constructor, .methodDeclaration, .methodSignature, .getAccessor, .setAccessor, .callSignature, .constructSignature, .indexSignature, .typeAssertionExpression:
        return node == parent.type
    case .callExpression, .newExpression, .taggedTemplateExpression:
        return parent.typeArguments.nodes.contains(node)
    default:
        break
    }
    return false
}

func isExpressionKind(_ kind: Kind) -> Bool {
    switch kind {
    case .conditionalExpression, .yieldExpression, .arrowFunction, .binaryExpression, .spreadElement, .asExpression, .omittedExpression, .partiallyEmittedExpression, .satisfiesExpression:
        return true
    default:
        break
    }
    return isUnaryExpressionKind(kind)
}

func isCommonJSContainingModuleKind(_ kind: ModuleKind) -> Bool {
    return kind == .commonJS || ModuleKind.node16 <= kind && kind <= .nodeNext
}

func compareNodePositions(_ n1: Node, _ n2: Node) -> Int {
    return compareTextRanges(n1.loc, n2.loc)
}

func nodeContainsPosition(_ node: Node, _ position: Int) -> Bool {
    return node.kind >= .firstNode && node.pos <= position && (position < node.end || position == node.end && node.kind == .endOfFile)
}

func tryGetClassExtendingExpressionWithTypeArguments(_ node: Node) -> Node {
    if !(node.kind == .expressionWithTypeArguments) {
        return .none
    }
    let (cls, isImplements) = tryGetClassImplementingOrExtendingHeritageClauseElement(node)
    if cls.exists && !isImplements {
        return cls
    }
    return .none
}

func findCloneInNode(_ node: Node, _ original: Node) -> Node {
    var node = node
    while true {
        if node.kind == original.kind && node.loc == original.loc {
            return node
        }
        let foundContainingChild = node.forEachChild({ (n: Node) -> Bool in
            if original.loc.containedBy(n.loc) {
                node = n
                return true
            }
            return false
        })
        if !foundContainingChild {
            return .none
        }
    }
}

func isCommaExpression(_ node: Node) -> Bool {
    return node.kind == .binaryExpression && node.asBinaryExpression.operatorToken.kind == .commaToken
}

func isImportMetaProperty(_ node: Node, _ name: Text) -> Bool {
    return node.kind == .metaProperty && node.asMetaProperty.keywordToken == .importKeyword && node.asMetaProperty.name.text == name
}

func isBindableStaticElementAccessExpression(_ node: Node, _ excludeThisKeyword: Bool) -> Bool {
    return isLiteralLikeElementAccess(node) && ((!excludeThisKeyword && node.expression.kind == .thisKeyword) || isEntityNameExpression(node.expression) || isBindableStaticAccessExpression(node.expression, true))
}

func isJSDocTypeAssertion(_ node: Node) -> Bool {
    if node.isNone || !(node.kind == .parenthesizedExpression) || !node.isInJavaScriptFile {
        return false
    }
    let expr = node.expression
    return expr.kind == .asExpression && expr.type.exists && expr.type.flags.has(.reparsed)
}

// GetJSDocRoot returns the containing JSDoc node for a node inside a JSDoc comment.
func getJSDocRoot(_ node: Node) -> Node {
    return findAncestor(node.parent, { n in n.kind == .jsDoc })
}

func getHeritageClause(_ node: Node, _ kind: Kind) -> Node {
    let clauses = getHeritageClauses(node)
    if clauses.exists {
        for clause in clauses.nodes {
            if clause.asHeritageClause.token == kind {
                return clause
            }
        }
    }
    return .none
}

func isPropertyAccessEntityNameExpression(_ node: Node, _ allowJS: Bool) -> Bool {
    return node.kind == .propertyAccessExpression && node.name.kind == .identifier && isEntityNameExpressionEx(node.expression, allowJS)
}

func isElementAccessEntityNameExpression(_ node: Node, _ allowJS: Bool) -> Bool {
    return node.kind == .elementAccessExpression && isStringOrNumericLiteralLike(node.asElementAccessExpression.argumentExpression) && isEntityNameExpressionEx(node.expression, allowJS)
}

// GetModuleInstanceState is used during binding as well as in transformations and tests, and therefore may be invoked
// with a node that does not yet have its `Parent` pointer set. In this case, an `ancestors` represents a stack of
// virtual `Parent` pointers that can be used to walk up the tree. Since `getModuleInstanceStateForAliasTarget` may
// potentially walk up out of the provided `Node`, merely setting the parent pointers for a given `ModuleDeclaration`
// prior to invoking `GetModuleInstanceState` is not sufficient. It is, however, necessary that the `Parent` pointers
// for all ancestors of the `Node` provided to `GetModuleInstanceState` have been set.
// Push a virtual parent pointer onto `ancestors` and return it.
func pushAncestor(_ ancestors: Slice<Node>, _ parent: Node) -> Slice<Node> {
    return ancestors.appending(parent)
}

func getModuleInstanceStateCached(_ node: Node, _ ancestors: Slice<Node>, _ visited: Map<Int, ModuleInstanceState>) -> ModuleInstanceState {
    var visited = visited
    if visited.isNone {
        visited = Map<Int, ModuleInstanceState>.make()
    }
    let nodeId = Int(node.raw)
    if case let (cached, ok) = visited.lookup(nodeId), ok {
        if cached != .unknown {
            return cached
        }
        return .nonInstantiated
    }
    visited[nodeId] = .unknown
    let result = getModuleInstanceStateWorker(node, ancestors, visited)
    visited[nodeId] = result
    return result
}

func nodeOrChildIsDecorated(_ useLegacyDecorators: Bool, _ node: Node, _ parent: Node, _ grandparent: Node) -> Bool {
    return nodeIsDecorated(useLegacyDecorators, node, parent, grandparent) || childIsDecorated(useLegacyDecorators, node, parent)
}

// Determines whether a node is the Block-like body of a function by walking the parent of the node
func isFunctionBlock(_ node: Node) -> Bool {
    return node.exists && node.kind == .block && node.parent.exists && node.parent.isFunctionLike
}

func isUnaryExpressionKind(_ kind: Kind) -> Bool {
    switch kind {
    case .prefixUnaryExpression, .postfixUnaryExpression, .deleteExpression, .typeOfExpression, .voidExpression, .awaitExpression, .typeAssertionExpression:
        return true
    default:
        break
    }
    return isLeftHandSideExpressionKind(kind)
}

func isLiteralLikeElementAccess(_ node: Node) -> Bool {
    return node.kind == .elementAccessExpression && isStringOrNumericLiteralLike(node.asElementAccessExpression.argumentExpression)
}

func getHeritageClauses(_ node: Node) -> NodeList {
    switch node.kind {
    case .classDeclaration:
        return node.asClassDeclaration.heritageClauses
    case .classExpression:
        return node.asClassExpression.heritageClauses
    case .interfaceDeclaration:
        return node.asInterfaceDeclaration.heritageClauses
    default:
        break
    }
    return .none
}

func getModuleInstanceStateWorker(_ node: Node, _ ancestors: Slice<Node>, _ visited: Map<Int, ModuleInstanceState>) -> ModuleInstanceState {
    var ancestors = ancestors
    // A module is uninstantiated if it contains only
    switch node.kind {
    case .interfaceDeclaration, .typeAliasDeclaration, .jsTypeAliasDeclaration:
        return .nonInstantiated
    case .enumDeclaration:
        if isEnumConst(node) {
            return .constEnumOnly
        }
    case .importDeclaration, .jsImportDeclaration, .importEqualsDeclaration:
        if !hasSyntacticModifier(node, .export) {
            return .nonInstantiated
        }
    case .exportDeclaration:
        let decl = node.asExportDeclaration
        if decl.moduleSpecifier.isNone && decl.exportClause.exists && decl.exportClause.kind == .namedExports {
            var state = ModuleInstanceState.nonInstantiated
            ancestors = pushAncestor(ancestors, node)
            ancestors = pushAncestor(ancestors, decl.exportClause)
            for specifier in decl.exportClause.elements.nodes {
                let specifierState = getModuleInstanceStateForAliasTarget(specifier, ancestors, visited)
                if specifierState > state {
                    state = specifierState
                }
                if state == .instantiated {
                    return state
                }
            }
            return state
        }
    case .moduleBlock:
        var state = ModuleInstanceState.nonInstantiated
        ancestors = pushAncestor(ancestors, node)
        node.forEachChild({ (n: Node) -> Bool in
            let childState = getModuleInstanceStateCached(n, ancestors, visited)
            switch childState {
            case .nonInstantiated:
                return false
            case .constEnumOnly:
                state = .constEnumOnly
                return false
            case .instantiated:
                state = .instantiated
                return true
            default:
                break
            }
            fatalError("Unhandled case in getModuleInstanceStateWorker")
        })
        return state
    case .moduleDeclaration:
        return getModuleInstanceState(node, ancestors, visited)
    default:
        break
    }
    return .instantiated
}

func isNullishCoalesce(_ node: Node) -> Bool {
    return node.kind == .binaryExpression && node.asBinaryExpression.operatorToken.kind == .questionQuestionToken
}

func getModuleInstanceStateForAliasTarget(_ node: Node, _ ancestors: Slice<Node>, _ visited: Map<Int, ModuleInstanceState>) -> ModuleInstanceState {
    var ancestors = ancestors
    let name = node.propertyNameOrName
    if name.kind != .identifier {
        // Skip for invalid syntax like this: export { "x" }
        return .instantiated
    }
    do {
        var (ancestors, p) = popAncestor(ancestors, node)
        while p.exists {
            if p.kind == .block || p.kind == .moduleBlock || p.kind == .sourceFile {
                var found = ModuleInstanceState.unknown
                let statementsAncestors = pushAncestor(ancestors, p)
                for statement in p.statements.nodes {
                    if nodeHasName(statement, name) {
                        let state = getModuleInstanceStateCached(statement, statementsAncestors, visited)
                        if found == .unknown || state > found {
                            found = state
                        }
                        if found == .instantiated {
                            return found
                        }
                        if statement.kind == .importEqualsDeclaration {
                            // Treat re-exports of import aliases as instantiated since they're ambiguous. This is consistent
                            // with `export import x = mod.x` being treated as instantiated:
                            //   import x = mod.x;
                            //   export { x };
                            found = .instantiated
                        }
                    }
                }
                if found != .unknown {
                    return found
                }
            }
            (ancestors, p) = popAncestor(ancestors, p)
        }
    }
    // Couldn't locate, assume could refer to a value
    return .instantiated
}

func nodeHasName(_ statement: Node, _ id: Node) -> Bool {
    let name = statement.name
    if name.exists {
        return name.kind == .identifier && name.text == id.text
    }
    if statement.kind == .variableStatement {
        let declarations = statement.asVariableStatement.declarationList.asVariableDeclarationList.declarations.nodes
        return declarations.some({ d in nodeHasName(d, id) })
    }
    return false
}

// If a virtual `Parent` exists on the stack, returns the previous stack entry and the virtual `Parent“.
// Otherwise, we return `nil` and the value of `node.Parent`.
func popAncestor(_ ancestors: Slice<Node>, _ node: Node) -> (Slice<Node>, Node) {
    if ancestors.isEmpty {
        return (.none, node.parent)
    }
    let n = ancestors.count - 1
    return (ancestors.prefix(n), ancestors[n])
}
