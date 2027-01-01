/// Makes one string for all texts that say the same. Tens of thousands of exports name the same few modules.
final class SharedStrings {
    private var known: [Text: String] = [:]

    subscript(_ text: Text) -> String {
        if let known = known[text] { return known }
        let string = text.string
        known[text] = string
        return string
    }
}
