/// The arguments of a function that takes another one, such as `(item) => {}` for `map`.
struct CallArguments {
    private enum Argument {
        /// A new function with these parameters.
        case function([String])
        case value(String)
        /// One of a few texts.
        case text(String)
    }

    private let checker: Checker
    /// What the function is a member of.
    private let receiver: Type
    private var arguments: [Argument] = []

    /// Nothing if it takes no function, or can do without.
    init?(of signatures: Slice<Signature>, _ checker: Checker, receiver: Type) {
        (self.checker, self.receiver) = (checker, receiver)
        guard let first = signatures.first, let place = placeOfFunction(in: first) else { return nil }
        // `reduce` has a version without a start value, which is rarely what you want.
        let others = signatures.filter { placeOfFunction(in: $0) == place }
        let signature = others.reduce(first) { checker.getMinArgumentCount($1) > checker.getMinArgumentCount($0) ? $1 : $0 }
        let count = max(checker.getMinArgumentCount(signature), place + 1 + (takesDelay(signature, after: place) ? 1 : 0))
        arguments = (0..<count).map { argument(at: $0, of: signature) }
    }

    /// The first function is what you want to write, even if it is not needed: `sort`, or the one of a test.
    private func placeOfFunction(in signature: Signature) -> Int? {
        let needed = checker.getMinArgumentCount(signature)
        let count = signature.parameters.count - (signatureHasRestParameter(signature) ? 1 : 0)
        guard let place = (0..<count).first(where: { function(at: $0, of: signature) != nil }) else { return nil }
        return place < needed || place == 0 || returnsNothing(signature) ? place : nil
    }

    private func returnsNothing(_ signature: Signature) -> Bool { checker.getReturnTypeOfSignature(signature).flags.has(.void) }

    /// `setTimeout` can do without one, but nobody does.
    private func takesDelay(_ signature: Signature, after place: Int) -> Bool {
        guard place == 0, !returnsNothing(signature), signature.parameters.count > 1 else { return false }
        return checker.getNonNullableType(checker.getTypeAtPosition(signature, 1)).flags.has(.number)
    }

    // MARK: Arguments

    private func argument(at place: Int, of signature: Signature) -> Argument {
        if let parameters = function(at: place, of: signature) { return .function(parameters) }
        let name = parameterName(at: place, of: signature)
        let type = checker.getTypeAtPosition(signature, place)
        let isText = everyType(checker.getBaseConstraintOrType(type)) { $0.flags.has(.stringLiteral) }
        return isText ? .text(name) : .value(name)
    }

    /// The parameters of the function that is wanted there. Nothing if it can be something else.
    private func function(at place: Int, of signature: Signature) -> [String]? {
        let type = checker.getTypeAtPosition(signature, place)
        let parts = (type.isUnion ? Array(type.types) : [type]).filter { !$0.flags.has(.nullable | .void) }
        var found: [[String]] = []
        for part in parts {
            if checker.getBaseConstraintOrType(part) == checker.globalFunctionType {
                found.append([])
            } else if let first = checker.getCallSignatures(part).first {
                found.append(parameters(of: first))
            } else if !part.flags.has(.object), !(part.flags.has(.string) && parts.contains(checker.globalFunctionType)) {
                // An object can be a listener too, and a timer takes the text of a script. Other values are as good as a function.
                return nil
            }
        }
        return found.min { $0.count < $1.count }
    }

    // MARK: Parameters

    private func parameters(of function: Signature) -> [String] {
        var count = min(checker.getParameterCount(function), checker.getMinArgumentCount(function))
        while count > 0, isRarelyUsed(count - 1, of: function) { count -= 1 }
        var names: [String] = []
        for place in 0..<count {
            let name = nicerName(for: parameterName(at: place, of: function))
            names.append(names.contains(name) ? name + String(place + 1) : name)
        }
        return names
    }

    /// The index, and the list itself, which come last.
    private func isRarelyUsed(_ place: Int, of function: Signature) -> Bool {
        let name = parameterName(at: place, of: function).lowercased()
        if name.hasSuffix("index") || name == "array" || name == "value2" { return true }
        return place > 0 && receiver.exists && checker.getTypeAtPosition(function, place) == receiver
    }

    private func parameterName(at place: Int, of signature: Signature) -> String {
        let name = checker.getParameterNameAtPosition(signature, place)
        // What is taken apart right away has no name.
        return isIdentifierText(name, .standard) && !name.hasPrefix(Text("__")) ? name.string : "value"
    }

    /// The names in TypeScript's own libraries are the same for everything.
    private func nicerName(for name: String) -> String {
        if name == "ev" { return "event" }
        guard receiver.exists, checker.isArrayLikeType(receiver) else { return name }
        return switch name {
        case "value", "currentValue": "item"
        case "previousValue": "result"
        default: name
        }
    }

    // MARK: Text

    var snippet: String {
        var text = SnippetText()
        text.write("(")
        for (index, argument) in arguments.enumerated() {
            if index > 0 { text.write(", ") }
            write(argument, to: &text)
        }
        text.write(")")
        text.end()
        return text.text
    }

    private func write(_ argument: Argument, to text: inout SnippetText) {
        switch argument {
        case .value(let name): text.addPlace(name)
        case .text(let name):
            text.write("\"")
            text.addPlace(name)
            text.write("\"")
        case .function(let parameters):
            text.write("(")
            for (index, name) in parameters.enumerated() {
                if index > 0 { text.write(", ") }
                text.addPlace(name)
            }
            text.write(") => {")
            text.addPlace()
            text.write("}")
        }
    }
}
