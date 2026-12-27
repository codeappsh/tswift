/// What kind of list is being parsed. Used to recover from errors: a token that makes no sense
/// here may belong to a list further out.
enum ParsingContext: UInt32 {
    case sourceElements, blockStatements, switchClauses, switchClauseStatements
    case typeMembers, classMembers, enumMembers
    case heritageClauseElement, variableDeclarations
    case objectBindingElements, arrayBindingElements
    case argumentExpressions, objectLiteralMembers
    case jsxAttributes, jsxChildren, arrayLiteralMembers
    case parameters, jsDocParameters, restProperties
    case typeParameters, typeArguments, tupleElementTypes
    case heritageClauses, importOrExportSpecifiers, importAttributes
    case jsDocComment

    static let count: UInt32 = 26
    @inline(__always) var bit: UInt32 { 1 << rawValue }
    @inline(__always) init(index: UInt32) { self = ParsingContext(rawValue: index).unsafelyUnwrapped }
}
