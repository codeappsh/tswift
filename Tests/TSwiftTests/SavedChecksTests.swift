import Foundation
import Testing
@testable import TSwift

extension SavedProject {
    /// Checks how many files are checked again, and that the errors are those of a run that starts from nothing.
    fileprivate func expect(checked: Int, _ comment: Comment, at location: SourceLocation = #_sourceLocation) throws {
        let (run, plain) = (try check(), try check("--no-cache"))
        #expect(run.errors == plain.errors, comment, sourceLocation: location)
        #expect(run.files - run.known == checked, comment, sourceLocation: location)
        let again = try check()
        #expect(again.errors == plain.errors && again.known == again.files, comment, sourceLocation: location)
    }
}

/// `main` uses `middle`, which uses `base`. Nothing uses `alone`.
private func makeProject() throws -> SavedProject {
    let project = try SavedProject()
    try project.write("source/base.ts", "export function size(text: string): number { return text.length }\nexport function pair() { return { a: 1 } }")
    try project.write("source/middle.ts", "import { pair, size } from './base';\nexport const both = [size('x'), pair()] as const;")
    try project.write("source/main.ts", "import { both } from './middle';\nconst text: string = both[1].a;")
    try project.write("source/alone.ts", "export const alone: string = 1;")
    #expect(try !project.check().errors.isEmpty)
    return project
}

@Test func onlyWhatAnEditCanReachIsCheckedAgain() throws {
    let project = try makeProject()
    try project.expect(checked: 0, "nothing changed")
    try project.write("source/alone.ts", "export const alone: string = 2; export const more = 1;")
    try project.expect(checked: 1, "nobody imports the file")
    try project.write("source/base.ts", "export function size(text: string): number { return text }\nexport function pair() { return { a: 1 } }")
    try project.expect(checked: 1, "a change inside a function that says what it returns")
    try project.write("source/base.ts", "export function size(text: string): number { return 1 }\nexport function pair() { const a = 2; return { a } }")
    try project.expect(checked: 1, "a function still returns the same type")
    try project.write("source/base.ts", "export function size(text: string): number { return 1 }\nexport function pair() { return { a: '' } }")
    try project.expect(checked: 3, "a function returns something else, which matters two files on")
    try project.write("source/base.ts", "export function size(text: string): string { return '' }\nexport function pair() { return { a: '' } }")
    try project.expect(checked: 3, "a type that others see")
}

@Test func typesDeclaredInsideFunctionsCount() throws {
    let project = try makeProject()
    try project.write("source/base.ts", "export function size(text: string) { return 1 }\nexport function pair() { class Pair { a = 1 }; return new Pair() }")
    try project.expect(checked: 3, "a class in place of an object")
    try project.write("source/base.ts", "export function size(text: string) { return 1 }\nexport function pair() { class Pair { a = '' }; return new Pair() }")
    try project.expect(checked: 3, "the class has the same name, but not the same members")
}

@Test func whatIsDeclaredForAllFilesReachesAll() throws {
    let project = try makeProject()
    try project.write("source/global.d.ts", "interface String { added: number }")
    #expect(try project.check().known == 0)
    try project.write("source/alone.ts", "export const alone: string = ''.added;")
    try project.expect(checked: 1, "a use of it")
    try project.write("source/global.d.ts", "interface String { added: string }")
    #expect(try project.check().known == 0)
    try project.expect(checked: 0, "nothing changed")
    try project.remove("source/global.d.ts")
    #expect(try project.check().known == 0)
    try project.expect(checked: 0, "nothing changed after it is gone")
}

@Test func additionsToAModuleReachWhoeverImportsIt() throws {
    let project = try makeProject()
    try project.write("source/shape.ts", "export interface Shape { a: string }")
    try project.write("source/adds.ts", "import './shape';\ndeclare module './shape' { interface Shape { b: string } }")
    try project.write("source/uses.ts", "import { Shape } from './shape';\nexport const shape: Shape = { a: '', b: '' };")
    _ = try project.check()
    try project.write("source/adds.ts", "import './shape';\ndeclare module './shape' { interface Shape { b: number } }")
    let (run, plain) = (try project.check(), try project.check("--no-cache"))
    #expect(run.errors == plain.errors && run.errors.contains("uses.ts") && run.known > 0)
}

@Test func filesThatComeAndGoAreNoticed() throws {
    let project = try makeProject()
    try project.write("source/alone.ts", "import { late } from './late';\nexport const alone: string = late;")
    try project.expect(checked: 1, "an import that leads nowhere")
    try project.write("source/late.ts", "export const late = 1;")
    let run = try project.check()
    #expect(try run.errors == project.check("--no-cache").errors && run.errors.contains("alone.ts"))
    try project.remove("source/late.ts")
    #expect(try project.check().errors == project.check("--no-cache").errors)
    try project.remove("source/base.ts")
    #expect(try project.check().errors == project.check("--no-cache").errors)
}

@Test func syntaxErrorsDoNotCostWhatWasKnown() throws {
    let project = try makeProject()
    try project.write("source/alone.ts", "export const = ;")
    #expect(try project.check().errors == project.check("--no-cache").errors)
    try project.write("source/alone.ts", "export const alone: string = 3;")
    try project.expect(checked: 1, "the mistake is gone")
}

@Test func otherProjectsCount() throws {
    let project = try SavedProject()
    let settings = #""lib": ["es5"], "types": [], "module": "esnext", "moduleResolution": "bundler", "strict": true"#
    try project.write("tsconfig.json", #"{"compilerOptions": {\#(settings)}, "include": ["source"], "references": [{"path": "core"}]}"#)
    try project.write("core/tsconfig.json", #"{"compilerOptions": {\#(settings), "composite": true}, "files": ["size.ts"]}"#)
    try project.write("core/size.ts", "export const size = 1;")
    try project.write("source/main.ts", "import { size } from '../core/size';\nexport const text: string = size;")
    #expect(try project.check().errors.contains("TS6305"))
    try project.write("core/size.d.ts", "export declare const size: number;")
    try project.expect(checked: 2, "the other project was built")
    #expect(try project.check().errors.contains("TS2322"))
    try project.write("core/tsconfig.json", #"{"compilerOptions": {\#(settings)}, "files": ["size.ts"]}"#)
    #expect(try project.check().errors.contains("TS6306"))
    #expect(try project.check("--no-cache").errors.contains("TS6306"))
}
