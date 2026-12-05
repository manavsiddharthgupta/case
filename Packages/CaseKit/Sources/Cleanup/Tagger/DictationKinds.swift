import Foundation

nonisolated enum DictationEngine: Equatable, Sendable {
    case undecided
    case appleSpeech
    case onDeviceRecognizer
    case parakeetV2
    case parakeetUltra
}

nonisolated enum DictationStyle: String, Codable, CaseIterable, Sendable {
    case polished
    case casual
}
