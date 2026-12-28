/// The keywords that go with a place.
enum KeywordGroup {
    case none, all, functionBody, classMember, interfaceMember, constructorParameter, type, assertion, typeKeyword, fromKeyword

    func contains(_ kind: Kind) -> Bool {
        switch self {
        case .none: false
        case .all: kind.isFunctionBodyKeyword || kind.isStatementStart || kind.isTypeKeyword && kind != .undefinedKeyword
        case .functionBody: kind.isFunctionBodyKeyword
        case .classMember: kind.isClassMemberKeyword
        case .interfaceMember: kind == .readonlyKeyword
        case .constructorParameter: kind.isParameterPropertyModifier
        case .type: kind.isTypeKeyword
        case .assertion: kind.isTypeKeyword || kind == .constKeyword
        case .typeKeyword: kind == .typeKeyword
        case .fromKeyword: kind == .fromKeyword
        }
    }

    func keywords(isJavaScript: Bool) -> [(name: StaticString, kind: Kind)] {
        if self == .none { return [] }
        return WellKnown.keywords.lazy.filter { contains($0.1) && !(isJavaScript && $0.1.isTypeScriptOnly) }.map { ($0.0, $0.1) }
    }
}

extension Kind {
    var isParameterPropertyModifier: Bool {
        self == .publicKeyword || self == .privateKeyword || self == .protectedKeyword || self == .readonlyKeyword || self == .overrideKeyword
    }

    var isClassMemberKeyword: Bool {
        switch self {
        case .abstractKeyword, .constructorKeyword, .getKeyword, .setKeyword, .asyncKeyword, .declareKeyword: true
        default: isClassMemberModifier
        }
    }

    fileprivate var isFunctionBodyKeyword: Bool {
        switch self {
        case .asyncKeyword, .awaitKeyword, .usingKeyword, .asKeyword, .satisfiesKeyword, .typeKeyword: true
        default: isReservedInModules && !isClassMemberKeyword
        }
    }

    /// Keywords that start a statement at the top of a file or namespace.
    fileprivate var isStatementStart: Bool {
        self == .declareKeyword || self == .moduleKeyword || self == .namespaceKeyword || self == .abstractKeyword
    }

    var isTypeKeyword: Bool {
        switch self {
        case .anyKeyword, .assertsKeyword, .bigIntKeyword, .booleanKeyword, .falseKeyword, .inferKeyword, .keyOfKeyword,
             .neverKeyword, .nullKeyword, .numberKeyword, .objectKeyword, .readonlyKeyword, .stringKeyword, .symbolKeyword,
             .typeOfKeyword, .trueKeyword, .voidKeyword, .undefinedKeyword, .uniqueKeyword, .unknownKeyword: true
        default: false
        }
    }

    /// Words that can start an expression or statement, but are fine as names too. Both are suggested then.
    var isAlsoCommonName: Bool {
        switch self {
        case .abstractKeyword, .asyncKeyword, .awaitKeyword, .declareKeyword, .moduleKeyword, .namespaceKeyword,
             .typeKeyword, .satisfiesKeyword, .asKeyword: true
        default: false
        }
    }

    fileprivate var isTypeScriptOnly: Bool {
        switch self {
        case .abstractKeyword, .anyKeyword, .bigIntKeyword, .booleanKeyword, .declareKeyword, .enumKeyword, .globalKeyword,
             .implementsKeyword, .inferKeyword, .interfaceKeyword, .isKeyword, .keyOfKeyword, .moduleKeyword, .namespaceKeyword,
             .neverKeyword, .numberKeyword, .objectKeyword, .overrideKeyword, .privateKeyword, .protectedKeyword, .publicKeyword,
             .readonlyKeyword, .stringKeyword, .symbolKeyword, .typeKeyword, .uniqueKeyword, .unknownKeyword: true
        default: false
        }
    }
}
