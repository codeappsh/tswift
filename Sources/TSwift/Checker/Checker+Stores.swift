/// Where each kind of result is kept. See `Results` for how.
///
/// Node slots: flags, symbol, type, signature, then the record with everything rarer.
/// Symbol slots: merged into, six for its type, alias, members and exports, then the same.
extension Checker {
    private func nodeRecord<Links: LinkRecord>(_ index: Int) -> LinkStore<Node, Links> {
        LinkStore(results, index: index, moreSlot: 4, moreCount: 10)
    }
    private func symbolRecord<Links: LinkRecord>(_ index: Int) -> LinkStore<Symbol, Links> {
        LinkStore(results, index: index, moreSlot: 9, moreCount: 15)
    }

    var nodeLinks: PlacedStore<Node, NodeLinks> { PlacedStore(results) }
    var symbolNodeLinks: PlacedStore<Node, SymbolNodeLinks> { PlacedStore(results) }
    var typeNodeLinks: PlacedStore<Node, TypeNodeLinks> { PlacedStore(results) }
    var signatureLinks: PlacedStore<Node, SignatureLinks> { PlacedStore(results) }

    var outerTypeParameterLinks: LinkStore<Node, OuterTypeParameterLinks> { nodeRecord(0) }
    var enumMemberLinks: LinkStore<Node, EnumMemberLinks> { nodeRecord(1) }
    var assertionLinks: LinkStore<Node, AssertionLinks> { nodeRecord(2) }
    var arrayLiteralLinks: LinkStore<Node, ArrayLiteralLinks> { nodeRecord(3) }
    var switchStatementLinks: LinkStore<Node, SwitchStatementLinks> { nodeRecord(4) }
    var jsxElementLinks: LinkStore<Node, JsxElementLinks> { nodeRecord(5) }
    var computedNameLinks: LinkStore<Node, ComputedNameNodeLinks> { nodeRecord(6) }
    var sourceFileLinks: LinkStore<SourceFileNode, SourceFileLinks> { LinkStore(results, index: 7, moreSlot: 4, moreCount: 10) }
    var declarationVisibility: LinkStore<Node, DeclarationVisibility> { nodeRecord(9) }
    var rareSignatureLinks: LinkStore<Node, RareSignatureLinks> { nodeRecord(8) }

    var mergedSymbols: PlacedStore<Symbol, MergedSymbolLinks> { PlacedStore(results) }
    var valueSymbolLinks: PlacedStore<Symbol, ValueSymbolLinks> { PlacedStore(results) }

    var symbolReferenceLinks: LinkStore<Symbol, SymbolReferenceLinks> { symbolRecord(0) }
    var mappedSymbolLinks: LinkStore<Symbol, MappedSymbolLinks> { symbolRecord(1) }
    var deferredSymbolLinks: LinkStore<Symbol, DeferredSymbolLinks> { symbolRecord(2) }
    var aliasSymbolLinks: LinkStore<Symbol, AliasSymbolLinks> { symbolRecord(3) }
    var moduleSymbolLinks: LinkStore<Symbol, ModuleSymbolLinks> { symbolRecord(4) }
    var lateBoundLinks: LinkStore<Symbol, LateBoundLinks> { symbolRecord(5) }
    var exportTypeLinks: LinkStore<Symbol, ExportTypeLinks> { symbolRecord(6) }
    var membersAndExportsLinks: LinkStore<Symbol, MembersAndExportsLinks> { symbolRecord(7) }
    var typeAliasLinks: LinkStore<Symbol, TypeAliasLinks> { symbolRecord(8) }
    var declaredTypeLinks: LinkStore<Symbol, DeclaredTypeLinks> { symbolRecord(9) }
    var spreadLinks: LinkStore<Symbol, SpreadLinks> { symbolRecord(10) }
    var varianceLinks: LinkStore<Symbol, VarianceLinks> { symbolRecord(11) }
    var reverseMappedSymbolLinks: LinkStore<Symbol, ReverseMappedSymbolLinks> { symbolRecord(12) }
    var markedAssignmentSymbolLinks: LinkStore<Symbol, MarkedAssignmentSymbolLinks> { symbolRecord(13) }
    var symbolContainerLinks: LinkStore<Symbol, ContainingSymbolLinks> { symbolRecord(14) }
}
