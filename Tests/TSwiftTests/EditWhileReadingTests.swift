import Testing
@testable import TSwift

/// Edits that come while the exports of all files are still being read in the background.
@Suite struct EditWhileReadingTests {
    @Test func filesComeAndGo() throws {
        var files = ["main.ts": ""]
        for number in 0..<60 {
            let next = "import { value\(number + 1) } from './file\(number + 1)'\n"
            files["file\(number).ts"] = "\(number < 59 ? next : "")export const value\(number) = \(number); export default value\(number)"
        }
        for round in 0..<4 {
            let example = try Example(files)
            // The first refers to other files than before, the second does not.
            #expect(try example.labels("import * as all from './file\(round)'; all.‸").contains("value\(round)"))
            #expect(try example.labels("import * as all from './file\(round)'; all.va‸").contains("value\(round)"))
            _ = try example.list("export const other = 1‸", in: "file7.ts")
            let text = try example.pick("value9", "val‸", in: "main.ts")
            #expect(text.contains("import { value9 } from \"./file9\""))
        }
    }
}
