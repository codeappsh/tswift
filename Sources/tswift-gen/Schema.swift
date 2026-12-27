import Foundation

/// One stored field of a node, in the order the parser fills them.
struct Field {
    enum Storage {
        case child, list          // visited by forEachChild
        case text, flags, raw     // one 32-bit slot
        case kind, bool           // packed in the header's 16 spare bits
    }
    var name: String
    var storage: Storage
    var isOptional: Bool
    var mask: String?
    var isBinderField = false
}

struct NodeType {
    var name: String
    var kinds: [String]
    var fields: [Field]
    var takesKind: Bool
}

struct Schema {
    var kinds: [String]
    var markers: [(name: String, value: String)]
    var types: [NodeType]

    init(path: String) throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let root = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let kindInfo = root["kinds"] as! [String: Any]
        kinds = (kindInfo["elements"] as! [Any]).compactMap { $0 as? String ?? ($0 as? [String: Any])?["name"] as? String }
        markers = (kindInfo["markers"] as! [[String: Any]]).map { ($0["name"] as! String, $0["value"] as! String) }
        let nodes = root["nodes"] as! [String: Any]
        let reader = TypeReader(bases: root["bases"] as! [String: [String: Any]],
                                aliases: kindInfo["aliases"] as! [String: Any], kinds: kinds)
        let definitions = nodes["definitions"] as! [String: [String: Any]]
        types = definitions.keys.sorted().map { reader.read($0, definitions[$0]!) }
    }
}

private struct TypeReader {
    let bases: [String: [String: Any]]
    let aliases: [String: Any]
    let kinds: [String]

    func read(_ name: String, _ definition: [String: Any]) -> NodeType {
        let members = definition["members"] as? [[String: Any]] ?? []
        let inherited = inheritedFields(definition["extends"])
        var fields: [Field] = []
        for member in members where (member["name"] as! String) != "Kind" {
            var merged = inherited[member["name"] as! String] ?? [:]
            merged.merge(member) { _, new in new }
            if merged["name"] as! String == "Flags" { continue }
            fields.append(makeField(merged))
        }
        for (fieldName, info) in inherited.sorted(by: { $0.key < $1.key })
        where info["goOnly"] as? Bool == true && !fields.contains(where: { $0.name == lowerName(fieldName) }) {
            fields.append(makeField(info.merging(["name": fieldName]) { a, _ in a }))
        }
        if name == "SourceFile" {
            fields.append(Field(name: "fileID", storage: .raw, isOptional: false, isBinderField: true))
        }
        let kindMember = members.first { $0["name"] as! String == "Kind" }
        let typeKinds = kindNames(name, definition, kindMember)
        return NodeType(name: name, kinds: typeKinds, fields: fields, takesKind: typeKinds.count > 1)
    }

    private func lowerName(_ name: String) -> String { fieldName(name) }

    private func inheritedFields(_ extends: Any?) -> [String: [String: Any]] {
        var result: [String: [String: Any]] = [:]
        for base in extends as? [String] ?? [] {
            let info = bases[base]!
            result.merge(inheritedFields(info["extends"])) { a, _ in a }
            for (name, field) in info["fields"] as? [String: [String: Any]] ?? [:] {
                if field["noGo"] as? Bool == true { continue }
                result[name] = field.merging(["name": name]) { a, _ in a }
            }
        }
        return result
    }

    private func makeField(_ info: [String: Any]) -> Field {
        let name = info["name"] as! String
        let isOptional = info["optional"] as? Bool ?? false
        if info["goOnly"] as? Bool == true {
            return Field(name: fieldName(name), storage: .raw, isOptional: true, isBinderField: true)
        }
        return Field(name: fieldName(name), storage: storage(info), isOptional: isOptional,
                     mask: info["bitmask"] as? String)
    }

    private func storage(_ info: [String: Any]) -> Field.Storage {
        let types = (info["type"] as? [String]) ?? [info["type"] as? String ?? ""]
        if types == ["string"] { return .text }
        if info["list"] != nil { return .list }
        if types == ["bool"] { return .bool }
        if types == ["TokenFlags"] { return .flags }
        if types == ["any"] { return .raw }
        if types[0].hasPrefix("SyntaxKind.") || types == ["ImportPhaseModifierSyntaxKind"] { return .kind }
        return .child
    }

    private func kindNames(_ name: String, _ definition: [String: Any], _ member: [String: Any]?) -> [String] {
        if let single = definition["kind"] as? String { return [single] }
        if let several = definition["kind"] as? [String] { return several }
        if let several = member?["type"] as? [String] { return several.map { String($0.dropFirst("SyntaxKind.".count)) } }
        if let parameters = definition["typeParameters"] as? [[String: Any]] {
            return expand(parameters[0]["constraint"] as! String)
        }
        return [name]
    }

    /// Expands a kind alias such as `KeywordTypeSyntaxKind` or a `FirstToken...LastToken` range.
    private func expand(_ alias: String) -> [String] {
        if let list = aliases[alias] as? [String] { return list.flatMap(expand) }
        if alias == "TokenSyntaxKind" { return [] }  // every remaining kind
        return [alias]
    }
}
