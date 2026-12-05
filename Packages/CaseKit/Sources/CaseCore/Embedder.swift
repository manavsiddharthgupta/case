public protocol Embedder: Sendable {
    var model: String { get }
    var closeEnough: Float { get }
    func documents(_ texts: [String]) async -> [[Float]]?
    func query(_ text: String) async -> [Float]?
}
