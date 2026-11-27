/// Turns text into meaning fingerprints: unit-length vectors where texts that mean similar things point the
/// same way. Each call returns nil while the model isn't ready, so callers fall back to keyword search.
public protocol Embedder: Sendable {
    /// The model and build the vectors came from. Vectors from different builds can't be compared.
    var model: String { get }
    /// A question and a text scoring at least this are about the same thing. It differs from model to model.
    var closeEnough: Float { get }
    func documents(_ texts: [String]) async -> [[Float]]?
    func query(_ text: String) async -> [Float]?
}
