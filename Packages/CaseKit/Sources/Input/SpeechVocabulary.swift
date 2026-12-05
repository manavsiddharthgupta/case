import CaseCore
import Cleanup
import Foundation
import os
import TranscribeCpp

public nonisolated struct SpeechBias: Sendable, Equatable {
    public var terms: [String]
    public var options: ParakeetVocabularyOptions
}

public nonisolated final class ScreenTerms: Sendable {
    private let state = OSAllocatedUnfairLock<(generation: UInt64, terms: [String])>(initialState: (0, []))

    public init() {}

    public var current: [String] { state.withLock { $0.terms } }
    public var generation: UInt64 { state.withLock { $0.generation } }

    func renew() {
        state.withLock { $0 = ($0.generation &+ 1, []) }
    }

    public func set(_ terms: [String], for generation: UInt64) {
        state.withLock { if $0.generation == generation { $0.terms = terms } }
    }
}

public nonisolated enum SpeechVocabulary {
    static let boost: Float = 1.5

    public static func dictationTerms(screen: [String]) -> [String] {
        Vocabulary.addingScreenWords(screen, after: Vocabulary.saved).map(\.term)
    }

    static func dictation(screen: [String]) -> SpeechBias? {
        bias(Vocabulary.addingScreenWords(screen, after: Vocabulary.saved), screen: screen)
    }

    static var meeting: SpeechBias? {
        bias(Vocabulary.saved, screen: [])
    }

    static func bias(_ entries: [VocabularyEntry], screen: [String]) -> SpeechBias? {
        let entries = Array(entries.prefix(Vocabulary.maxBiasedTerms))
        guard !entries.isEmpty else { return nil }
        var soundsLike: [(term: Int32, spelling: String)] = []
        for (index, entry) in entries.enumerated() {
            for spelling in entry.soundsLike { soundsLike.append((Int32(index), spelling)) }
        }
        let contextual = entries.enumerated().compactMap { index, entry -> Int32? in
            let onScreen = screen.contains { $0.lowercased() == entry.term.lowercased() }
            let corroborated = onScreen ? !ShortTerms.isStopword(entry.term) : ShortTerms.isCorroborated(entry.term, onScreen: false)
            return corroborated ? Int32(index) : nil
        }
        return SpeechBias(terms: entries.map(\.term),
                          options: ParakeetVocabularyOptions(boost: boost, soundsLike: soundsLike, contextualTerms: contextual))
    }
}
