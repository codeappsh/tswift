/// Finds where the name at a place is defined, the way Microsoft's language service does.
///
/// All of it is worked out when somebody asks: checking a project keeps nothing for it. Must run inside of its checker.
struct DefinitionSearch {
    let program: Program
    let checker: Checker
    let navigator: FileNavigator
    let file: ProgramFile
    let position: Int

    /// The places are in bytes. Nothing if the place has no name, or one that isn't defined anywhere.
    func run() -> DefinitionList? {
        if let list = reference ?? documentedParameter { return list }
        guard let node = touchedNode else { return nil }
        let places = places(for: node)
        return places.isEmpty ? nil : DefinitionList(word: navigator.start(of: node)..<node.end, places: places)
    }

    private var touchedNode: Node? {
        let node = navigator.comment(at: position) == nil ? navigator.nameTouching(position) : navigator.wordInComment(at: position)
        return node.exists && node.isTokenWithText && node.kind != .endOfFile ? node : nil
    }

    private func places(for node: Node) -> [Definition] {
        if isModuleName(node), let path = path(ofModule: node) { return [Definition(path: path, range: 0..<0)] }
        if let path = path(ofFileImportedAs: node) { return [Definition(path: path, range: 0..<0)] }
        var places: [Definition] = []
        for declaration in declarations(for: node) {
            guard let place = place(of: declaration), !places.contains(place) else { continue }
            places.append(place)
        }
        return places
    }

    /// Where the name of a declaration is.
    func place(of declaration: Node) -> Definition? {
        guard declaration.exists, declaration.sourceFile.exists else { return nil }
        let file = declaration.sourceFile.file
        if declaration.kind == .sourceFile { return Definition(path: file.options.fileName, range: 0..<0) }
        let name = getNameOfDeclaration(declaration).or(declaration)
        let start = name.isMissing ? name.pos : skipTrivia(file.source, name.pos)
        return Definition(path: file.options.fileName, range: start..<max(start, name.end))
    }

    // MARK: Declarations

    private func declarations(for node: Node) -> [Node] {
        switch node.kind {
        case .overrideKeyword:
            let member = overriddenMember(at: node)
            if member.exists { return Array(member.declarations) }
        case .identifier where isLabelOfJump(node):
            let label = findAncestor(node.parent) { $0.kind == .labeledStatement && $0.label.text == node.text }
            if label.exists { return [label.label] }
        case .caseKeyword, .defaultKeyword:
            guard node.kind == .caseKeyword || node.parent.kind == .defaultClause else { break }
            let statement = findAncestorKind(node.parent, .switchStatement)
            if statement.exists { return [navigator.firstToken(of: statement)] }
        case .returnKeyword, .yieldKeyword, .awaitKeyword:
            let function = findAncestor(node, isFunctionLikeDeclaration)
            if function.exists { return [function] }
        default: break
        }
        return withCalledDeclaration(declarationsOfSymbol(at: node), at: node)
    }

    private func isLabelOfJump(_ node: Node) -> Bool {
        (node.parent.kind == .breakStatement || node.parent.kind == .continueStatement) && node.parent.label == node
    }

    private func declarationsOfSymbol(at node: Node) -> [Node] {
        // `{ name }` is both a property and the variable it is filled with. The variable comes first.
        if node.kind == .identifier, node.parent.kind == .shorthandPropertyAssignment {
            return Array(checker.getResolvedSymbol(node).declarations) + declarationsOfExpectedProperty(at: node)
        }
        if let property = declarationsOfDestructuredProperty(at: node) { return property }

        let node = nameAfterKeyword(node)
        var symbol = checker.symbol(at: node)
        if symbol.exists {
            if node.kind == .constructorKeyword, symbol.flags.has(.class), !symbol.flags.has(.function | .variable) {
                symbol = member(SymbolName.constructor, of: symbol).or(symbol)
            }
            if symbol.flags.has(.alias) {
                let target = checker.resolveAlias(symbol)
                if !checker.isUnknownSymbol(target) { symbol = target }
            }
            let expected = declarationsOfExpectedProperty(at: node)
            if !expected.isEmpty { return expected }
            if !symbol.declarations.isEmpty { return Array(symbol.declarations) }
        }
        return Array(checker.getIndexSignaturesAtLocation(node))
    }

    private func member(_ name: Text, of symbol: Symbol) -> Symbol { symbol.members.exists ? symbol.members[name] : .none }

    /// `const`, `function` or `class` stand for what they declare.
    private func nameAfterKeyword(_ node: Node) -> Node {
        guard node.kind.isKeyword else { return node }
        if node.parent.kind == .variableDeclarationList {
            let first = node.parent.asVariableDeclarationList.declarations.nodes.first ?? .none
            return first.exists ? first.name.or(node) : node
        }
        // The `this` of `this.size` is no such word.
        guard node.parent.kind != .propertyAccessExpression, canHaveSymbol(node.parent), node.parent.name.exists,
              node.pos < node.parent.name.pos else { return node }
        return node.parent.name
    }

    /// In `{ size } = box` or `({ size }) => 1`, the property that `size` comes from.
    private func declarationsOfDestructuredProperty(at node: Node) -> [Node]? {
        let element = node.parent
        guard isPropertyName(node), element.kind == .bindingElement, element.parent.kind == .objectBindingPattern,
              element.asBindingElement.dotDotDotToken.isNone, node == element.propertyName.or(element.name),
              case (let name, true) = tryGetTextOfPropertyName(node) else { return nil }
        let type = checker.getTypeAtLocation(element.parent)
        let types = type.flags.has(.union) ? type.types : .of(type)
        return types.flatMap { type in
            let property = checker.getPropertyOfType(type, name)
            return property.exists ? Array(property.declarations) : []
        }
    }

    /// What `override` overrides.
    private func overriddenMember(at node: Node) -> Symbol {
        let member = findAncestor(node, isClassElement)
        guard member.exists, member.name.exists else { return .none }
        let element = getClassExtendsHeritageElement(findAncestor(member) { $0.isClassLike })
        guard element.exists else { return .none }
        let expression = skipOuterExpressions(element.expression, .parentheses)
        let base = expression.kind == .classExpression ? expression.symbol : checker.symbol(at: expression)
        guard base.exists else { return .none }
        let type = hasStaticModifier(member) ? checker.getTypeOfSymbol(base) : checker.getDeclaredTypeOfSymbol(base)
        return checker.getPropertyOfType(type, getTextOfPropertyName(member.name))
    }
}

extension Checker {
    /// The symbol a node of the tree or of a comment stands for.
    fileprivate func symbol(at node: Node) -> Symbol { getSymbolAtLocation(getReparsedNodeForNode(node), true) }
}

extension DefinitionSearch {
    // MARK: Calls

    /// A call leads to the overload that it uses, rather than to all of them. `new` leads to the class and its constructor.
    fileprivate func withCalledDeclaration(_ declarations: [Node], at node: Node) -> [Node] {
        let called = calledDeclaration(at: node)
        guard called.exists, !(isJSXTag(node.parent) && isLikeConstructor(called)) else { return declarations }
        let symbol = checker.symbol(at: nameAfterKeyword(node))
        guard symbol.exists, checker.getRootSymbols(symbol).some({ matches($0, called) }) else {
            return declarations.filter { $0 != called } + [called]
        }
        guard called.kind == .constructor else { return [called] }
        return declarations.filter { $0 != called && $0.isClassLike } + [called]
    }

    /// The function that is called with the name at `node`. Nothing for a type of functions: a variable that has one is
    /// what somebody wants to see.
    private func calledDeclaration(at node: Node) -> Node {
        let target = findAncestor(node) { !($0.parent.exists && $0.parent.kind == .propertyAccessExpression && $0.parent.name == $0) }
        guard target.exists, target.parent.exists, isCallLikeExpression(target.parent),
              getInvokedExpression(target.parent) == target else { return .none }
        let signature = checker.getResolvedSignature(target.parent, nil, .normal)
        guard signature.exists, signature.declaration.exists, signature.declaration.isFunctionLike,
              signature.declaration.kind != .functionType else { return .none }
        return signature.declaration
    }

    private func isJSXTag(_ node: Node) -> Bool { node.kind == .jsxOpeningElement || node.kind == .jsxSelfClosingElement }

    private func isLikeConstructor(_ node: Node) -> Bool {
        switch node.kind {
        case .constructor, .constructorType, .callSignature, .constructSignature: true
        default: false
        }
    }

    private func matches(_ symbol: Symbol, _ called: Node) -> Bool {
        let own = called.symbol
        if symbol == own || own.exists && symbol == own.parent { return true }
        let parent = called.parent
        guard parent.exists else { return false }
        return isAssignmentExpression(parent, false) || !isCallLikeExpression(parent) && canHaveSymbol(parent) && symbol == parent.symbol
    }

    // MARK: Properties of objects

    /// For the name of a property in an object or of an attribute in JSX, the property of the type that is expected there.
    fileprivate func declarationsOfExpectedProperty(at node: Node) -> [Node] {
        let element = objectElement(at: node)
        guard element.exists else { return [] }
        let type = checker.contextualType(element.parent, .none)
        guard type.exists else { return [] }
        var properties = checker.expectedProperties(for: element, in: type)
        // The type may only have the property because it was inferred from this very object.
        if properties.contains(where: { isDeclared($0, by: node) }) {
            let type = checker.contextualType(element.parent, .ignoreNodeInferences)
            let others = type.exists ? checker.expectedProperties(for: element, in: type) : []
            if !others.isEmpty { properties = others }
        }
        return properties.flatMap { Array($0.declarations) }
    }

    private func isDeclared(_ property: Symbol, by name: Node) -> Bool {
        let declaration = property.valueDeclaration
        return declaration.exists && declaration.parent.exists && declaration.parent.kind == .objectLiteralExpression
            && isObjectLiteralElement(declaration) && declaration.name == name
    }

    private func objectElement(at node: Node) -> Node {
        var element = node.parent
        switch node.kind {
        case .stringLiteral, .noSubstitutionTemplateLiteral, .numericLiteral:
            if element.kind == .computedPropertyName { element = element.parent }
        case .identifier, .jsxNamespacedName: break
        default: return .none
        }
        let isElement = isObjectLiteralElement(element) || element.kind == .jsxAttribute || element.kind == .jsxSpreadAttribute
        guard isElement, element.parent.kind == .objectLiteralExpression || element.parent.kind == .jsxAttributes,
              element.name.exists, element.name == node || element.name == node.parent else { return .none }
        return element
    }
}

extension Checker {
    /// The properties that something in an object can be, given the type the object should have.
    fileprivate func expectedProperties(for element: Node, in type: Type) -> [Symbol] {
        let name = getTextOfPropertyName(element.name)
        if name.isEmpty { return [] }
        func properties(_ types: some Sequence<Type>) -> [Symbol] {
            var found: [Symbol] = []
            for type in types {
                let property = getPropertyOfType(type, name)
                if property.exists, !found.contains(property) { found.append(property) }
            }
            return found
        }
        guard type.flags.has(.union) else { return properties([type]) }
        let fitting = type.types.filter { !isTypeInvalidDueToUnionDiscriminant($0, element.parent) }
        return properties(fitting.isEmpty ? Array(type.types) : fitting)
    }
}
