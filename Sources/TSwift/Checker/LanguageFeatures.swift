/// The first version of JavaScript that has each feature.
enum LanguageFeature {
    static let exponentiation = ScriptTarget.es2016
    static let asyncFunctions = ScriptTarget.es2017
    static let forAwaitOf = ScriptTarget.es2018
    static let asyncGenerators = ScriptTarget.es2018
    static let asyncIteration = ScriptTarget.es2018
    static let objectSpreadRest = ScriptTarget.es2018
    static let bindinglessCatch = ScriptTarget.es2019
    static let bigInt = ScriptTarget.es2020
    static let nullishCoalesce = ScriptTarget.es2020
    static let optionalChaining = ScriptTarget.es2020
    static let logicalAssignment = ScriptTarget.es2021
    static let topLevelAwait = ScriptTarget.es2022
    static let classFields = ScriptTarget.es2022
    static let privateNamesAndClassStaticBlocks = ScriptTarget.es2022
    static let shebangComments = ScriptTarget.esnext
    static let usingAndAwaitUsing = ScriptTarget.esnext
    static let classAndClassElementDecorators = ScriptTarget.esnext
}
let languageFeatureMinimumTarget = LanguageFeature.self
