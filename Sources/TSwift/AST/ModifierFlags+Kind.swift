extension ModifierFlags {
    init(modifier kind: Kind) {
        self = switch kind {
        case .staticKeyword: .static
        case .publicKeyword: .public
        case .protectedKeyword: .protected
        case .privateKeyword: .private
        case .abstractKeyword: .abstract
        case .accessorKeyword: .accessor
        case .exportKeyword: .export
        case .declareKeyword: .ambient
        case .constKeyword: .const
        case .defaultKeyword: .default
        case .asyncKeyword: .async
        case .readonlyKeyword: .readonly
        case .overrideKeyword: .override
        case .inKeyword: .in
        case .outKeyword: .out
        case .decorator: .decorator
        default: .none
        }
    }
}
