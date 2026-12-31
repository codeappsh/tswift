import Foundation
import TSwift

/// TypeScript's own declarations of what JavaScript and browsers offer: Microsoft's `lib.*.d.ts` files, unchanged.
///
/// They are apart from the rest because finding them takes Foundation, which would slow down the start of the
/// command-line tool.
public enum TypeScriptLibrary {
    public static let directory = Bundle.module.path(forResource: "Declarations", ofType: nil)!
}

extension ProjectSession {
    /// Loads a project with the declarations that come with this package.
    public convenience init?(path: String) {
        self.init(path: path, libraryDirectory: TypeScriptLibrary.directory)
    }

    /// The same for files that no configuration covers.
    public convenience init(looseFilesIn folder: String) {
        self.init(looseFilesIn: folder, libraryDirectory: TypeScriptLibrary.directory)
    }
}
