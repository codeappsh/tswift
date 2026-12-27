/// Properties, with the types they may have, that pick some members of a union.
protocol Discriminator: AnyObject {
    func len() -> Int
    func name(_ index: Int) -> Text
    func matches(_ index: Int, _ type: Type) -> Bool
}

extension ObjectLiteralDiscriminator: Discriminator {}
extension TypeDiscriminator: Discriminator {}
