/// For the checker, which merges symbols and so adds to them.
extension Symbol {
    var membersForAdding: SymbolTable {
        if members.isNone { members = .make() }
        return members
    }

    var exportsForAdding: SymbolTable {
        if exports.isNone { exports = .make() }
        return exports
    }

    var isConstEnumOrConstEnumOnlyModule: Bool { isConstEnumSymbol(self) || flags.has(.constEnumOnlyModule) }

    /// The meanings of the name inside of its module, together with those of what it exports.
    var combinedLocalAndExportSymbolFlags: SymbolFlags { exportSymbol.exists ? flags | exportSymbol.flags : flags }

    /// `declare module "name"`, as opposed to a namespace.
    var isExternalModule: Bool { flags.has(.module) && isAmbientModuleSymbolName(name) }

    /// What `#name` is stored under in this class.
    func privateName(_ name: Text) -> Text {
        var builder = TextBuilder()
        builder.append(SymbolName.internalPrefix)
        builder.append("#\(raw)@")
        builder.append(name)
        return builder.ownText
    }
}

extension TextBuilder {
    /// A text that is compared by its contents, as the binder makes them for private names.
    fileprivate var ownText: Text {
        CurrentArena.use { arena in
            withPaddedBytes { start, count in Text(raw: makeText(start, count, TextHash.of(start, count), in: &arena).raw | 1) }
        }
    }
}

extension Text {
    /// Whether this is what `Symbol.privateName` made.
    var isPrivateName: Bool { count > 1 && self[0] == SymbolName.internalPrefix && self[1] == 0x23 }
}
