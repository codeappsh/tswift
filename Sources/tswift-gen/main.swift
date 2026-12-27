import Foundation

// Usage: swift run tswift-gen <path to a TypeScript checkout> <path to Sources/TSwift>
let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    print("usage: tswift-gen <TypeScript checkout> <Sources/TSwift>")
    exit(1)
}
let (checkout, target) = (arguments[1], arguments[2])
let schema = try Schema(path: checkout + "/tools/scripts/tsc/ast.json")
try emitKinds(schema).write(to: target + "/AST/Generated/Kind.swift")
try emitNodes(schema).write(to: target + "/AST/Generated/Nodes.swift")
try emitFactory(schema).write(to: target + "/AST/Generated/NodeFactory+Make.swift")
try emitDiagnostics(goSource: checkout + "/tsc/internal/diagnostics/diagnostics_generated.go")
    .write(to: target + "/Diagnostics/Generated/Messages.swift")
try emitSyntaxFlags(goAST: checkout + "/tsc/internal/ast").write(to: target + "/AST/Generated/Flags.swift")
try emitSymbolFlags(goInternal: checkout + "/tsc/internal").write(to: target + "/AST/Generated/SymbolFlags.swift")
try emitUnicode(checkout).write(to: target + "/Core/Generated/IdentifierRanges.swift")
try emitCheckerFlags(goInternal: checkout + "/tsc/internal").write(to: target + "/Checker/Generated/CheckerFlags.swift")
try emitRecords().write(to: target + "/Checker/Generated/Records.swift")
