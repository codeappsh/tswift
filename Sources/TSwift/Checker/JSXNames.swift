/// The names in the `JSX` namespace that tell the checker how to check elements.
enum JSXNames {
    static let jsx = Text("JSX")
    static let intrinsicElements = Text("IntrinsicElements")
    static let elementClass = Text("ElementClass")
    static let elementAttributesProperty = Text("ElementAttributesProperty")
    static let elementChildrenAttribute = Text("ElementChildrenAttribute")
    static let element = Text("Element")
    static let elementType = Text("ElementType")
    static let intrinsicAttributes = Text("IntrinsicAttributes")
    static let intrinsicClassAttributes = Text("IntrinsicClassAttributes")
    static let libraryManagedAttributes = Text("LibraryManagedAttributes")
}
