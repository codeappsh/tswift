import Foundation

/// Turns a Go block of `PrefixName Type = 1 << 3` constants into a Swift flag set with known values.
struct FlagsEmitter {
    let goType: String
    let swiftType: String
    private var values: [String: UInt64] = [:]
    private var order: [(name: String, value: UInt64)] = []

    init(goType: String, swiftType: String? = nil, source: String, prefixes: [String]? = nil) {
        self.goType = goType
        self.swiftType = swiftType ?? goType
        read(source, prefixes ?? [goType])
    }

    private mutating func read(_ source: String, _ prefixes: [String]) {
        var waiting: [(name: String, prefixLength: Int, expression: String, iota: UInt64)] = []
        var iota: UInt64 = 0
        var lastExpression = ""
        for line in source.split(separator: "\n", omittingEmptySubsequences: false) {
            let code = stripComment(String(line)).trimmingCharacters(in: .whitespaces)
            if code == "const (" { iota = 0; lastExpression = ""; continue }
            guard line.hasPrefix("\t"), let prefix = prefixes.first(where: code.hasPrefix) else { continue }
            let parts = code.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2 { lastExpression = parts[1] }
            waiting.append((String(parts[0].split(separator: " ")[0]), prefix.count, lastExpression, iota))
            iota += 1
        }
        // A constant may use ones declared further down.
        while !waiting.isEmpty {
            let before = waiting.count
            waiting.removeAll { item in
                let tokens = tokenize(item.expression)
                guard tokens.allSatisfy({ !isName($0) || values[$0] != nil }) else { return false }
                var evaluator = Evaluator(tokens: tokens, values: values, iota: item.iota)
                let value = evaluator.expression()
                values[item.name] = value
                order.append((String(item.name.dropFirst(item.prefixLength)), value))
                return true
            }
            precondition(waiting.count < before, "unknown constants in \(waiting.map(\.expression))")
        }
    }

    private func isName(_ token: String) -> Bool { token.first!.isLetter && token != "iota" }

    func emit(to out: inout Output) {
        out.line("struct \(swiftType): FlagSet {")
        out.line("var raw: UInt32", indent: 1)
        out.line("@inline(__always) init(raw: UInt32) { self.raw = raw }", indent: 1)
        for (name, value) in order {
            let literal = "0x" + String(value & 0xFFFF_FFFF, radix: 16)
            out.line("@inline(__always) static var \(flagName(name)): Self { Self(raw: \(literal)) }", indent: 1)
        }
        out.line("}")
        out.line()
    }

    private func flagName(_ name: String) -> String {
        let lowered = lowerCamel(name)
        return ["public", "private", "static", "default", "in", "let", "enum", "class", "any", "internal", "is"].contains(lowered)
            ? "`\(lowered)`" : lowered
    }
}

private func stripComment(_ line: String) -> String {
    line.range(of: "//").map { String(line[..<$0.lowerBound]) } ?? line
}

private func tokenize(_ text: String) -> [String] {
    var tokens: [String] = []
    var characters = Array(text)[...]
    while let first = characters.first {
        if first.isWhitespace { characters.removeFirst(); continue }
        if first.isLetter || first.isNumber || first == "_" {
            let word = characters.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
            tokens.append(String(word))
            characters = characters.dropFirst(word.count)
        } else if characters.starts(with: "<<") || characters.starts(with: "&^") {
            tokens.append(String(characters.prefix(2)))
            characters = characters.dropFirst(2)
        } else {
            tokens.append(String(characters.removeFirst()))
        }
    }
    return tokens
}

private struct Evaluator {
    var tokens: [String]
    let values: [String: UInt64]
    let iota: UInt64

    mutating func expression() -> UInt64 {
        var value = product()
        while let next = tokens.first, next == "|" || next == "-" || next == "+" {
            tokens.removeFirst()
            let right = product()
            value = next == "|" ? value | right : next == "-" ? value &- right : value &+ right
        }
        return value
    }

    private mutating func product() -> UInt64 {
        var value = unary()
        while let next = tokens.first, ["<<", "&", "&^"].contains(next) {
            tokens.removeFirst()
            let right = unary()
            value = next == "<<" ? value << right : next == "&" ? value & right : value & ~right
        }
        return value
    }

    private mutating func unary() -> UInt64 {
        let token = tokens.removeFirst()
        if token == "^" { return ~unary() }
        if token == "(" {
            defer { tokens.removeFirst() }
            return expression()
        }
        if token == "iota" { return iota }
        if let number = UInt64(token) { return number }
        guard let value = values[token] else { fatalError("unknown constant \(token)") }
        return value
    }
}

func emitSyntaxFlags(goAST directory: String) throws -> Output {
    var out = Output()
    func source(_ file: String) throws -> String { try String(contentsOfFile: directory + "/" + file, encoding: .utf8) }
    FlagsEmitter(goType: "NodeFlags", source: try source("nodeflags.go")).emit(to: &out)
    FlagsEmitter(goType: "TokenFlags", source: try source("tokenflags.go")).emit(to: &out)
    FlagsEmitter(goType: "ModifierFlags", source: try source("modifierflags.go")).emit(to: &out)
    FlagsEmitter(goType: "SubtreeFacts", source: try source("subtreefacts.go"),
                 prefixes: ["SubtreeFacts", "Subtree"]).emit(to: &out)
    return out
}

func emitSymbolFlags(goInternal directory: String) throws -> Output {
    var out = Output()
    for (type, file) in [("SymbolFlags", "ast/symbolflags.go"), ("CheckFlags", "ast/checkflags.go"),
                         ("FlowFlags", "ast/flow.go"), ("ContainerFlags", "binder/binder.go")] {
        let source = try String(contentsOfFile: directory + "/" + file, encoding: .utf8)
        FlagsEmitter(goType: type, source: source).emit(to: &out)
    }
    return out
}

func emitCheckerFlags(goInternal directory: String) throws -> Output {
    var out = Output()
    let types = try String(contentsOfFile: directory + "/checker/types.go", encoding: .utf8)
    for type in ["TypeFlags", "ObjectFlags", "ElementFlags", "IndexFlags", "AccessFlags", "VarianceFlags",
                 "ContextFlags", "NodeCheckFlags"] {
        FlagsEmitter(goType: type, source: types).emit(to: &out)
    }
    FlagsEmitter(goType: "SignatureFlags", source: types, prefixes: ["SignatureFlags", "signatureFlags"]).emit(to: &out)
    return out
}
