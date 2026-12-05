import Foundation
import os

public enum SpeechCleanup {
    public enum Recognizer: Sendable {
        case apple
        case parakeet

        var engine: DictationEngine {
            switch self {
            case .apple: .appleSpeech
            case .parakeet: .parakeetV2
            }
        }
    }

    public static func prepare() {
        CleanupV3Engine.shared.prepare()
    }

    public static var isInstalled: Bool {
        CleanupV3Engine.shared.isInstalled
    }

    public static func clean(_ text: String, heardBy recognizer: Recognizer, language: String, terms: [String] = []) async -> String {
        guard EnglishCasing.isEnglish(language),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return text }
        let quoted = PairedQuotes.apply(text)
        let tagged = await tag(quoted, heardBy: recognizer, terms: terms) ?? quoted
        return EnglishCasing.apply(tagged, language: language, terms: terms)
    }

    private static func tag(_ text: String, heardBy recognizer: Recognizer, terms: [String]) async -> String? {
        let started = ContinuousClock.now
        let tagged = await CleanupV3Engine.shared.clean(text, engine: recognizer.engine, style: .polished, protectedTerms: terms)
        let took = Int((ContinuousClock.now - started) / .milliseconds(1))
        if tagged != nil {
            log.info("Cleanup ran in \(took, privacy: .public) ms")
        } else {
            log.info("Cleanup gave nothing in \(took, privacy: .public) ms (installed: \(isInstalled, privacy: .public)), so the words are as heard")
        }
        return tagged
    }

    private static let log = Logger(subsystem: "com.manav.case", category: "voice")
}
