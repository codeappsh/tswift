/// Names of class and interface members.
extension CompletionSearch {
    /// The parameters of a constructor can start with `private` and such.
    func collectConstructorKeywords() -> Outcome {
        guard contextToken.exists else { return .notThisPlace }
        let isStart = contextToken.kind == .openParenToken || contextToken.kind == .commaToken
        guard isStart ? contextToken.parent.kind == .constructor : contextToken.isConstructorParameter else { return .notThisPlace }
        group = .none
        allowsNewNames = true
        keywords = .constructorParameter
        return .found
    }

    /// Members that a base class or interface has, to override or implement.
    func collectClassMembers() -> Outcome {
        let owner = objectTypeAroundCursor
        guard owner.exists else { return .notThisPlace }
        group = .member
        allowsNewNames = true
        keywords = !owner.isClassLike ? .interfaceMember : .classMember
        if contextToken.exists, contextToken.kind == .asteriskToken { keywords = .none }
        guard owner.isClassLike, contextToken.exists else { return .found }
        let modifiers = modifiersOfMember
        if modifiers.has(.private) { return .found }
        for member in missingMembers(of: owner, modifiers) {
            let declaration = member.valueDeclaration
            let isComputed = declaration.exists && isClassElement(declaration) && declaration.name.exists
                && declaration.name.kind == .computedPropertyName
            add(member, .normal, isComputed ? .computedName : [])
        }
        return .found
    }

    private var modifiersOfMember: ModifierFlags {
        let member = contextToken.kind == .semicolonToken ? contextToken.parent.parent : contextToken.parent
        var modifiers: ModifierFlags = isClassElement(member) ? member.modifierFlags : .none
        // The parser may have taken a modifier for the name of a property.
        if contextToken.kind == .identifier, !isEditing(contextToken) {
            switch contextToken.keyword {
            case .privateKeyword: modifiers |= .private
            case .staticKeyword: modifiers |= .static
            case .overrideKeyword: modifiers |= .override
            default: break
            }
        }
        if member.kind == .classStaticBlockDeclaration { modifiers |= .static }
        return modifiers
    }

    private func missingMembers(of owner: Node, _ modifiers: ModifierFlags) -> Slice<Symbol> {
        let isStaticMember = modifiers.has(.static)
        var existing: Set<Text> = []
        for member in owner.members.nodes where !isEditing(member) {
            switch member.kind {
            case .propertyDeclaration, .methodDeclaration, .getAccessor, .setAccessor:
                if !member.modifierFlags.has(.private), isStatic(member) == isStaticMember {
                    existing.insert(getPropertyNameForPropertyNameNode(member.name))
                }
            default: break
            }
        }
        var missing: Slice<Symbol> = .none
        for base in baseTypes(of: owner, onlyClasses: modifiers.has(.override)) {
            var type = checker.getTypeAtLocation(base)
            if isStaticMember { type = type.symbol.exists ? checker.getTypeOfSymbolAtLocation(type.symbol, owner) : .none }
            if type.exists { missing.append(contentsOf: checker.getPropertiesOfType(type)) }
        }
        return missing.filtered {
            !existing.contains(symbolName($0)) && !$0.declarationList.isEmpty
                && !getDeclarationModifierFlagsFromSymbol($0).has(.private)
                && !($0.valueDeclaration.exists && isPrivateIdentifierClassElementDeclaration($0.valueDeclaration))
        }
    }

    private func baseTypes(of owner: Node, onlyClasses: Bool) -> [Node] {
        let base = getClassExtendsHeritageElement(owner)
        let interfaces = onlyClasses ? [] : Array(getImplementsHeritageClauseElements(owner))
        return (base.exists ? [base] : []) + interfaces
    }

    // MARK: The class

    /// The class, interface or type literal whose member can be named at the cursor.
    private var objectTypeAroundCursor: Node {
        if let owner = objectTypeOfLocation { return owner }
        guard contextToken.exists else { return .none }
        // `class C { blah` and then `constructor` on the next line.
        let isAfterProperty = contextToken.kind == .identifier && contextToken.parent.kind == .propertyDeclaration
        if location.kind == .constructorKeyword || isAfterProperty && location.isClassLike {
            return findAncestor(contextToken) { $0.isClassLike }
        }
        switch contextToken.kind {
        case .equalsToken: return .none
        case .semicolonToken, .closeBraceToken:
            if location.isInObjectType, location.parent.name == location { return location.parent.parent }
            return location.isObjectType ? location : .none
        case .openBraceToken, .commaToken: return contextToken.parent.isObjectType ? contextToken.parent : .none
        default:
            guard location.isObjectType else { return .none }
            if !isOnCursorLine(contextToken.end) { return location }
            let owner = contextToken.parent.parent
            let group: KeywordGroup = owner.exists && owner.isClassLike ? .classMember : .interfaceMember
            return contextToken.kind == .asteriskToken || group.contains(contextToken.keyword) ? owner : .none
        }
    }

    /// Goes by what the cursor touches. Nothing if that does not say.
    private var objectTypeOfLocation: Node? {
        switch location.kind {
        case .endOfFile:
            let last = location.parent.statements.nodes.last
            return last.exists && last.isObjectType && !navigator.hasChild(last, .closeBraceToken) ? last : nil
        case .privateIdentifier where location.parent.kind == .propertyDeclaration: return findAncestor(location) { $0.isClassLike }
        case .identifier:
            if location.keyword != .unknown { return Node.none }
            if location.parent.kind == .propertyDeclaration, location.parent.initializer == location { return Node.none }
            return location.isInObjectType ? findAncestor(location) { $0.isObjectType } : nil
        default: return nil
        }
    }
}
