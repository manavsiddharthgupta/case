import CaseCore

public struct Tool: Sendable {
    public struct Result: Sendable, Equatable {
        public var text: String
        public var isError: Bool

        public init(_ text: String, isError: Bool = false) {
            self.text = text
            self.isError = isError
        }

        public static func error(_ text: String) -> Result { Result(text, isError: true) }
    }

    public var name: String
    public var description: String
    public var schema: JSON
    public var run: @Sendable (JSON) async -> Result

    public init(name: String, description: String, schema: JSON = .object(["type": "object"]), run: @escaping @Sendable (JSON) async -> Result) {
        self.name = name
        self.description = description
        self.schema = schema
        self.run = run
    }
}
