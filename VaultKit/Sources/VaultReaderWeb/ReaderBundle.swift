import Foundation

/// The foliate-js reader bundle in Resources/reader (`make apple-reader`).
public enum ReaderBundle {
    /// The bundled reader directory.
    public static var directory: URL? {
        Bundle.module.url(forResource: "reader", withExtension: nil)
    }
}
