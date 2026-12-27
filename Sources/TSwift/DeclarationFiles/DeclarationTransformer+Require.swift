extension DeclarationTransformer {
    func transformCjsRequireVariableDeclaration(_ input: VariableDeclaration) -> Node {
        let specifier = rewriteModuleSpecifier(input.node, input.initializer.asCallExpression.arguments.nodes[0])
        if input.name.kind == .identifier {
            // `const x = require("something")` -> `import x = require("something")`
            return f.makeImportEqualsDeclaration(modifiers: .none, isTypeOnly: false, name: input.name, moduleReference: f.makeExternalModuleReference(expression: specifier))
        } else if input.name.kind == .arrayBindingPattern {
            // TODO: Is this actually reachable? should we error on this?
            return .none
        } else {
            // `const {x, y: z} = require("something")` -> `import {x, y as z} from "something"`
            let b = input.name.asBindingPattern
            let importsAllBindings = canTransformCjsRequireToImport(input.node)
            var importSpecifiers: Slice<Node> = .none
            for elem in b.elements.nodes {
                if !(elem.name.kind == .identifier) {
                    continue  // nested destructuring, bail
                }
                if !importsAllBindings && !isCjsRequireImportableBinding(elem) {
                    continue  // declared as a variable by transformVariableDeclaration
                }
                var propertyName = elem.propertyName
                if propertyName.exists && !(propertyName.kind == .identifier) && !(propertyName.kind == .stringLiteral) {
                    // numeric and literal computed keys aren't valid import names, so normalize them to an identifier or string
                    var text = getPropertyNameForPropertyNameNode(propertyName)
                    if propertyName.kind == .computedPropertyName && isSignedNumericLiteral(propertyName.expression) {
                        // the property key is the string form of the number, so `[-0]` names property "0"
                        text = Text(number: Double(javaScript: text))
                    }
                    if isIdentifierText(text, .standard) {
                        propertyName = f.makeIdentifier(text: text)
                    } else {
                        propertyName = f.makeStringLiteral(text: text, tokenFlags: .none)
                    }
                }
                importSpecifiers.append(f.makeImportSpecifier(isTypeOnly: false, propertyName: propertyName, name: elem.name))
            }
            if !importsAllBindings && importSpecifiers.isEmpty {
                return .none
            }
            return f.makeImportDeclaration(.importDeclaration, modifiers: .none, importClause: f.makeImportClause(phaseModifier: .unknown, name: .none, namedBindings: f.makeNamedImports(elements: f.makeNodeList(importSpecifiers))), moduleSpecifier: specifier, attributes: .none)
        }
    }
}

func canTransformCjsRequireToImport(_ decl: Node) -> Bool {
    let name = decl.name
    if !(name.kind == .objectBindingPattern) {
        return true
    }
    for elem in name.asBindingPattern.elements.nodes {
        if !isCjsRequireImportableBinding(elem) {
            return false
        }
    }
    return true
}

func isCjsRequireImportableBinding(_ elem: Node) -> Bool {
    let propertyName = elem.propertyName
    return elem.name.kind == .identifier && elem.asBindingElement.dotDotDotToken.isNone && (propertyName.isNone || !isDynamicName(propertyName))
}
