import Testing
@testable import TSwift

/// What a file looks like after a suggested name was picked that needs an import.
@Suite struct ImportEditTests {
    private let files = [
        "main.ts": "", "main.js": "", "b.ts": "export const beta = 1, Bravo = 2; export interface Box {} export class Bus {}",
        "a.ts": "export const alpha = 1; export default function start() {}", "c.ts": "export const gamma = 1",
    ]

    /// Picks `name` at the cursor, and returns the file without the line that the cursor is in.
    private func pick(_ name: String, _ text: String, options: [String: String] = [:], in path: String = "main.ts") throws -> String {
        let example = try Example(files, options: options)
        let result = try example.pick(name, text + name.prefix(1) + "‸", in: path)
        return String(result.dropLast(name.count))
    }

    // MARK: New statements

    @Test func firstImportGoesToTheTop() throws {
        #expect(try pick("beta", "const x = 1;\n") == "import { beta } from \"./b\";\n\nconst x = 1;\n")
        #expect(try pick("start", "'use strict';\nconst x = 1;\n") == "'use strict';\n\nimport start from \"./a\";\n\nconst x = 1;\n")
    }

    @Test func firstImportGoesBelowTheHeader() throws {
        let header = "// Copyright\n"
        #expect(try pick("beta", header + "\n// about x\nconst x = 1;\n")
            == header + "\nimport { beta } from \"./b\";\n\n// about x\nconst x = 1;\n")
        #expect(try pick("beta", "// about x\nconst x = 1;\n") == "import { beta } from \"./b\";\n\n// about x\nconst x = 1;\n")
    }

    @Test func importsStaySorted() throws {
        let (a, b, c) = ("import { alpha } from './a';\n", "import { beta } from './b';\n", "import { gamma } from './c';\n")
        #expect(try pick("beta", a + c) == a + b + c)
        #expect(try pick("alpha", b + c) == a + b + c)
        #expect(try pick("gamma", a + b) == a + b + c)
        #expect(try pick("alpha", c + b) == c + b + a)
    }

    @Test func styleOfTheFileIsKept() throws {
        #expect(try pick("beta", "import { alpha } from './a'\r\nconst x = 1\r\n") == "import { alpha } from './a'\r\nimport { beta } from './b'\r\nconst x = 1\r\n")
    }

    @Test func typesMayNeedAnImportOfTheirOwn() throws {
        #expect(try pick("Box", "let x: ", options: ["verbatimModuleSyntax": "true"]) == "import type { Box } from \"./b\";\n\nlet x: ")
        #expect(try pick("beta", "let x = ", options: ["verbatimModuleSyntax": "true"]) == "import { beta } from \"./b\";\n\nlet x = ")
    }

    // MARK: Existing statements

    @Test func namesGoWhereTheyBelong() throws {
        #expect(try pick("beta", "import { Bus } from './b';\n") == "import { beta, Bus } from './b';\n")
        #expect(try pick("Bus", "import { beta } from './b';\n") == "import { beta, Bus } from './b';\n")
        #expect(try pick("Bravo", "import { beta, Bus } from './b';\n") == "import { beta, Bravo, Bus } from './b';\n")
        #expect(try pick("beta", "import {} from './b';\n") == "import { beta } from './b';\n")
    }

    @Test func namesOnLinesOfTheirOwn() throws {
        #expect(try pick("Bus", "import {\n  beta,\n  Bravo, // note\n} from './b';\n") == "import {\n  beta,\n  Bravo,\n  Bus, // note\n} from './b';\n")
        #expect(try pick("Bravo", "import {\n  beta,\n  // about the bus\n  Bus\n} from './b';\n")
            == "import {\n  beta,\n  Bravo,\n  // about the bus\n  Bus\n} from './b';\n")
        #expect(try pick("beta", "import {\n\tBus\n} from './b';\n") == "import {\n\tbeta,\n\tBus\n} from './b';\n")
    }

    @Test func defaultsAndNamesShareAnImport() throws {
        #expect(try pick("alpha", "import start from './a';\n") == "import start, { alpha } from './a';\n")
        #expect(try pick("start", "import { alpha } from './a';\n") == "import start, { alpha } from './a';\n")
    }

    @Test func aWholeModuleIsUsedByItsName() throws {
        let example = try Example(files)
        #expect(try example.pick("beta", "import * as b from './b';\nb‸", in: "main.ts") == "import * as b from './b';\nb.beta")
    }

    // MARK: Dropping `type`

    @Test func valuesTurnATypeImportIntoAFullOne() throws {
        #expect(try pick("beta", "import type { Box } from './b';\n") == "import { beta, type Box } from './b';\n")
    }

    @Test func importedTypesBecomeValues() throws {
        #expect(try pick("Bus", "import type { Bus } from './b';\nnew ") == "import { Bus } from './b';\nnew ")
        #expect(try pick("Bus", "import { type Bus } from './b';\nnew ") == "import { Bus } from './b';\nnew ")
        #expect(try pick("Bus", "import { beta, type Box, type Bus } from './b';\nnew ") == "import { beta, Bus, type Box } from './b';\nnew ")
        #expect(try pick("Bus", "import type { Box, Bus } from './b';\nnew ", options: ["verbatimModuleSyntax": "true"])
            == "import { Bus, type Box } from './b';\nnew ")
    }
}
