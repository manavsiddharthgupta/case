public struct Confirmation: Sendable, Equatable {
    public var title: String
    public var detail: String?
    public var action: String

    public init(title: String, detail: String? = nil, action: String) {
        self.title = title
        self.detail = detail
        self.action = action
    }
}

public typealias Confirm = @Sendable (Confirmation) async -> Bool
