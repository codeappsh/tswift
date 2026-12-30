/// Where a name is defined.
public struct Definition: Sendable, Hashable {
    public let path: String
    /// Its name there, or all of it if it has none. Empty at the start of the file if the whole file is meant.
    public var range: Range<Int>
}

public struct DefinitionList: Sendable, Equatable {
    /// The name, string or keyword that was asked about.
    public var word: Range<Int>
    /// Several if there are, such as an interface that is declared in parts. Never empty.
    public var places: [Definition]
}
