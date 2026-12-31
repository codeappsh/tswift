import Foundation
import Testing
@testable import TSwift

/// Where the name at the cursor is defined.
@Suite struct DefinitionTests {
    /// Each place as its file, its line and the text there. A whole file has no text.
    private func places(_ text: String, in path: String = "main.ts", _ example: Example) throws -> [String] {
        try example.definitions(text, in: path)
    }

    @Test func namesInTheSameFile() throws {
        let example = try Example(["main.ts": "export {}"])
        #expect(try places("const size = 1\nexport const twice = si‸ze * 2", example) == ["main.ts:1 size"])
        #expect(try places("function f(size: number) { return size‸ }", example) == ["main.ts:1 size"])
        #expect(try places("type Size = 1\nexport let a: ‸Size", example) == ["main.ts:1 Size"])
        #expect(try places("outer: for (;;) { break out‸er }", example) == ["main.ts:1 outer"])
    }

    @Test func nothingWhereThereIsNoName() throws {
        let example = try Example(["main.ts": "export {}"])
        #expect(try places("export const a = 1 ‸ ;", example) == [])
        #expect(try places("export const a = miss‸ing", example) == [])
        #expect(try places("// a commen‸t\nexport const a = 1", example) == [])
        #expect(try places("‸", example) == [])
    }

    @Test func importsLeadToTheOtherFile() throws {
        let example = try Example([
            "lib/size.ts": "// first\nexport const size = 1\nexport default function area() {}", "lib/index.ts": "export * from './size'\nexport { size as length } from './size'",
            "style.css": "a {}",
        ], options: ["paths": #"{"~/*":["./*"]}"#])
        #expect(try places("import { si‸ze } from './lib'", example) == ["lib/size.ts:2 size"])
        #expect(try places("import { size } from './lib'\nsi‸ze", example) == ["lib/size.ts:2 size"])
        #expect(try places("import { length } from '~/lib'\nlen‸gth", example) == ["lib/size.ts:2 size"])
        #expect(try places("import area from '~/lib/size'\nar‸ea()", example) == ["lib/size.ts:3 area"])
        #expect(try places("import * as lib from './lib'\nlib.si‸ze", example) == ["lib/size.ts:2 size"])
        #expect(try places("import './li‸b'", example) == ["lib/index.ts:1 "])
        #expect(try places("export * from '~/lib/si‸ze'", example) == ["lib/size.ts:1 "])
        #expect(try places("import './style.cs‸s'", example) == ["style.css:1 "])
        #expect(try places("import './gon‸e'", example) == [])
    }

    /// With and without a `declare module "*.vue"`, which says nothing about any one of them.
    @Test(arguments: [[:], ["shims.d.ts": "declare module '*.vue' { const component: { name: string }; export default component }"]])
    func namesOfFilesThatAreNotChecked(shims: [String: String]) throws {
        let files = [
            "ui/Card.vue": "<script></script>", "ui/index.ts": "export { default as Card } from './Card.vue'\nexport * from './size'",
            "ui/size.ts": "export const size = 1",
        ]
        let example = try Example(files.merging(shims) { own, _ in own }, options: ["paths": #"{"~/*":["./*"]}"#])
        #expect(try places("import Ca‸rd from './ui/Card.vue'", example) == ["ui/Card.vue:1 "])
        #expect(try places("import Card from './ui/Card.vue'\nCa‸rd", example) == ["ui/Card.vue:1 "])
        #expect(try places("import Card from './ui/Card.vue'\nexport default { components: { Ca‸rd } }", example) == ["ui/Card.vue:1 "])
        #expect(try places("import Card from '~/ui/Card.vue'\nCa‸rd", example) == ["ui/Card.vue:1 "])
        #expect(try places("import Card from '~/ui/Ca‸rd.vue'", example) == ["ui/Card.vue:1 "])
        #expect(try places("import { Card } from './ui'\nCa‸rd", example) == ["ui/Card.vue:1 "])
        #expect(try places("import Card from './ui/Card.vue'\nexport const a = <Ca‸rd />", in: "main.tsx", example) == ["ui/Card.vue:1 "])
        #expect(try places("import { size } from './ui'\nsi‸ze", example) == ["ui/size.ts:1 size"])
        #expect(try !places("import Gone from './ui/Gone.vue'\nGo‸ne", example).contains { $0.contains(".vue") })
        try Data("<p/>".utf8).write(to: URL(filePath: "\(example.folder)/ui/Gone.vue"))
        #expect(try places("import Gone from './ui/Gone.vue'\nGo‸ne", example) == ["ui/Gone.vue:1 "])
    }

    @Test func packages() throws {
        let example = try Example([
            "node_modules/box/package.json": #"{"name":"box","types":"box.d.ts"}"#, "node_modules/box/box.d.ts": "export declare class Box { open(): void }",
        ])
        #expect(try places("import { Box } from 'box'\nnew Box().op‸en()", example) == ["node_modules/box/box.d.ts:1 open"])
        #expect(try places("import { Box } from 'bo‸x'", example) == ["node_modules/box/box.d.ts:1 "])
    }

    /// What `tsc` writes for `src/box.ts`.
    @Test func declarationsLeadToTheCodeTheyWereMadeFrom() throws {
        let files = [
            "node_modules/box/package.json": #"{"name":"box","types":"dist/box.d.ts"}"#,
            "node_modules/box/dist/box.d.ts": "export declare const lid = 1;\nexport declare const size = 2;\n//# sourceMappingURL=box.d.ts.map",
            "node_modules/box/dist/box.d.ts.map": #"{"version":3,"file":"box.d.ts","sourceRoot":"","sources":["../src/box.ts"],"names":[],"mappings":"AAEA,eAAO,MAAM,GAAG,IAAI,CAAA;AACpB,eAAO,MAAM,IAAI,IAAI,CAAA"}"#,
        ]
        let text = "import { size } from 'box'\nsi‸ze"
        #expect(try places(text, Example(files)) == ["node_modules/box/dist/box.d.ts:2 size"])
        let source = ["node_modules/box/src/box.ts": "// é\n\nexport const lid = 1\nexport const size = 2\n"]
        #expect(try places(text, Example(files.merging(source) { a, _ in a })) == ["node_modules/box/src/box.ts:4 size"])
    }

    @Test func members() throws {
        let example = try Example(["box.ts": "export interface Box { size: number }\nexport class Lid { static top = 1; open() {} }\nexport class Cap extends Lid {}"])
        #expect(try places("import { Box } from './box'\nexport const f = (box: Box) => box.si‸ze", example) == ["box.ts:1 size"])
        #expect(try places("import { Box } from './box'\nexport const box: Box = { si‸ze: 1 }", example) == ["box.ts:1 size"])
        #expect(try places("import { Box } from './box'\nexport const f = ({ si‸ze }: Box) => 1", example) == ["box.ts:1 size"])
        #expect(try places("import { Box } from './box'\nconst size = 1\nexport const box: Box = { si‸ze }", example) == ["main.ts:2 size", "box.ts:1 size"])
        #expect(try places("import { Cap } from './box'\nCap.to‸p", example) == ["box.ts:2 top"])
        #expect(try places("import { Cap } from './box'\nexport class A extends Cap { over‸ride open() {} }", example) == ["box.ts:2 open"])
        #expect(try places("declare const all: { [key: string]: number }\nall.any‸thing", example) == ["main.ts:1 [key: string]: number"])
    }

    @Test func thisLeadsToTheClass() throws {
        let example = try Example(["main.ts": "export {}"])
        #expect(try places("class A {\nsize = 1\nf() { return th‸is.size } }", example) == ["main.ts:1 A"])
        #expect(try places("class A {\nsize = 1\nf() { return this.si‸ze } }", example) == ["main.ts:2 size"])
    }

    @Test func modulesThatAreOnlyDeclared() throws {
        let example = try Example(["declared.d.ts": "declare module '*.css' {}\ndeclare module 'plain' {}", "style.css": "a {}"])
        #expect(try places("import './style.cs‸s'", example) == ["style.css:1 "])
        #expect(try places("import './gone.cs‸s'", example) == ["declared.d.ts:1 '*.css'"])
        #expect(try places("import 'pla‸in'", example) == ["declared.d.ts:2 'plain'"])
    }

    @Test func callsLeadToTheirOverload() throws {
        let example = try Example(["main.ts": "export {}"])
        let overloads = "declare function f(a: string): void\ndeclare function f(a: number): void\n"
        #expect(try places(overloads + "f‸(1)", example) == ["main.ts:2 f"])
        #expect(try places(overloads + "export const g = f‸", example) == ["main.ts:1 f", "main.ts:2 f"])
        #expect(try places("class A {\nconstructor() {} }\nnew A‸()", example) == ["main.ts:1 A", "main.ts:2 constructor() {}"])
        #expect(try places("const f = () => 1\nf‸()", example) == ["main.ts:1 f"])
    }

    @Test func interfacesInParts() throws {
        let example = try Example(["main.ts": "export {}"])
        #expect(try places("interface A { a: 1 }\ninterface A { b: 1 }\nexport let a: A‸", example) == ["main.ts:1 A", "main.ts:2 A"])
    }

    @Test func componentsAndTheirProps() throws {
        let example = try Example(["button.tsx": "export function Button(props: { label: string }) { return null }"])
        let start = "import { Button } from './button'\nexport const a = "
        #expect(try places(start + "<But‸ton label=\"\" />", in: "main.tsx", example) == ["button.tsx:1 Button"])
        #expect(try places(start + "<Button la‸bel=\"\" />", in: "main.tsx", example) == ["button.tsx:1 label"])
    }

    @Test func keywords() throws {
        let example = try Example(["main.ts": "export {}"])
        #expect(try places("export func‸tion f() {}", example) == ["main.ts:1 f"])
        #expect(try places("switch (1) {\ncas‸e 1: }", example) == ["main.ts:1 switch"])
        #expect(try places("function f() {\nretur‸n 1 }", example) == ["main.ts:1 f"])
    }

    @Test func comments() throws {
        let example = try Example(["box.ts": "export interface Box { size: number }"], options: ["allowJs": "true", "checkJs": "true"])
        #expect(try places("/** @param {import('./box').Bo‸x} box */\nexport function f(box) {}", in: "main.js", example) == ["box.ts:1 Box"])
        #expect(try places("/** @param {string} bo‸x */\nexport function f(box) {}", in: "main.js", example) == ["main.js:2 box"])
        #expect(try places("const size = 1\n/** See {@link si‸ze} for more. */\nexport const a = 1", example) == ["main.ts:1 size"])
        #expect(try places("const size = 1\n/** The si‸ze */\nexport const a = size", example) == [])
    }

    @Test func documentedParameters() throws {
        let example = try Example(["main.ts": "export {}"])
        #expect(try places("/** @param bo‸x The box */\nexport function f(a: 1, box: 2) {}", example) == ["main.ts:2 box"])
        #expect(try places("class A {\n/** @param bo‸x The box */\nconstructor(box: 2) {}\n}", example) == ["main.ts:3 box"])
        #expect(try places("/** @param bo‸x The box */\nexport function f(a: 1) {}", example) == [])
    }

    @Test func references() throws {
        let example = try Example(["global.d.ts": "declare const all: 1"])
        #expect(try places("/// <reference path=\"./glo‸bal.d.ts\" />\nexport {}", example) == ["global.d.ts:1 "])
    }

    @Test func placesAreInUTF16() throws {
        let example = try Example(["box.ts": "/* 😀é */ export const size = 1"])
        #expect(try places("import { size } from './box'; '😀é'; si‸ze", example) == ["box.ts:1 size"])
        let list = try #require(try example.definitionList("'😀é'; const a = 1; ‸a"))
        #expect(list.word == 20..<21 && list.places.map(\.range) == [13..<14])
    }

    @Test func editsInOtherFilesCount() throws {
        let example = try Example(["box.ts": "export const size = 1"])
        #expect(try places("import { size } from './box'\nsi‸ze", example) == ["box.ts:1 size"])
        _ = example.problems("\n\nexport const size = 1", in: "box.ts")
        #expect(try places("import { size } from './box'\nsi‸ze", example) == ["box.ts:3 size"])
    }

    /// The same checker finds the errors.
    @Test func leaveNothingBehind() throws {
        let text = "function f(a: string): void\nfunction f(a: number): void\nfunction f(a: any) {}\nexport const b: { c: 1 } = { c: 2 }\nf(true)\nf‸({ d: 1 })"
        let example = try Example(["main.ts": "export {}"])
        let before = try #require(example.problems(text.replacing("‸", with: ""), in: "main.ts"))
        let fresh = try Example(["main.ts": "export {}"])
        for place in text.replacing("‸", with: "").indices {
            _ = try fresh.definitionList(text.replacing("‸", with: "").inserting("‸", at: place))
        }
        #expect(before.count == 3 && fresh.problems(text.replacing("‸", with: ""), in: "main.ts") == before)
    }
}

extension String {
    fileprivate func inserting(_ character: Character, at place: Index) -> String {
        var text = self
        text.insert(character, at: place)
        return text
    }
}
