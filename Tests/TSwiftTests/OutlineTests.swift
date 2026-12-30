import Testing
@testable import TSwift

/// The list of what a file declares.
@Suite struct OutlineTests {
    /// Each one as its kind and its name behind what it is in, with the name taken from the text.
    private func outline(_ text: String, in path: String = "main.ts") -> [String] {
        OutlineItem.all(in: text, path: path).map { item in
            let name = String(decoding: Array(text.utf16)[item.range], as: UTF16.self)
            return "\(item.kind) \((item.containers + [name.isEmpty ? "(\(item.name))" : name]).joined(separator: "."))"
        }
    }

    @Test func declarations() {
        #expect(outline("""
            import { a } from './a'
            /** é 😀 */
            export async function load<T>(x: T) { const inside = 1; function helper() {} }
            interface Shape { size: number; draw(): void }
            type Name = string
            enum Color { red }
            namespace Tools { export const cut = 1 }
            """) == ["function load", "function load.helper", "interface Shape", "class Name", "enum Color", "module Tools", "variable Tools.cut"])
    }

    @Test func classes() {
        #expect(outline("class A { private size = 1\n private constructor() {}\n get b() { return 1 }\n static c() {}\n #d() {}\n e = () => {} }")
            == ["class A", "constructor A.constructor", "method A.b", "method A.c", "method A.#d", "method A.e"])
    }

    @Test func variables() {
        #expect(outline("const a = 1, b = () => { const c = 1; const d = () => 2 }\nconst { e, f: [g] } = x\nfor (const i of x) {}\nconst api = { save() {}, load: async () => {}, size: 1 }")
            == ["variable a", "function b", "function b.d", "variable e", "variable g", "variable api", "method api.save", "method api.load"])
    }

    @Test func otherFiles() {
        #expect(outline("export default function () { return <A b={() => 1} /> }\nconst B = memo(function C() {})", in: "main.tsx") == ["function (default)", "variable B"])
        #expect(outline("function a() {}\n/** @typedef {string} T */", in: "main.js") == ["function a"])
    }

    @Test func unfinishedCode() {
        #expect(outline("function a() { if (\nclass B { c( }\nconst = \nfunction") .first == "function a")
        #expect(outline("") == [])
    }
}
