public struct Confirmation: Sendable, Equatable, Codable {
    public var title: String
    public var detail: String?

    public init(title: String, detail: String? = nil) {
        self.title = title
        self.detail = detail
    }
}

public typealias Confirm = @Sendable (Confirmation) async -> Bool
