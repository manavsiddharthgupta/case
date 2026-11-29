import CaseCore
import Foundation

public struct Tool: Sendable {
    public struct Result: Sendable, Equatable {
        public var text: String
        public var isError: Bool
        /// A picture for Claude to see, after the text.
        public var image: Image?

        public init(_ text: String, isError: Bool = false, image: Image? = nil) {
            self.text = text
            self.isError = isError
            self.image = image
        }

        public static func error(_ text: String) -> Result { Result(text, isError: true) }
    }

    public struct Image: Sendable, Equatable {
        public var data: Data
        /// Like "image/jpeg".
        public var type: String

        public init(data: Data, type: String) {
            self.data = data
            self.type = type
        }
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
