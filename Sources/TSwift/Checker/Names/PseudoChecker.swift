/// Works out types from the source alone, for what isolated declarations allow.
final class PseudoChecker {
    let strictNullChecks: Bool
    let exactOptionalPropertyTypes: Bool

    init(strictNullChecks: Bool, exactOptionalPropertyTypes: Bool) {
        self.strictNullChecks = strictNullChecks
        self.exactOptionalPropertyTypes = exactOptionalPropertyTypes
    }
}
