@testable import Cleanup
import XCTest

final class EnglishCasingTests: XCTestCase {
    func apply(_ text: String, _ language: String = "en", terms: [String] = []) -> String {
        EnglishCasing.apply(text, language: language, terms: terms)
    }

    func testListsAreLowercase() {
        for list in [EnglishCasing.abbreviations, EnglishCasing.commandLineOnly, EnglishCasing.commandLineSubcommands,
                     EnglishCasing.nonPronounPredecessors, EnglishCasing.pureContinuationWords,
                     EnglishCasing.danglingContinuationAdverbs, EnglishCasing.clauseDanglers,
                     EnglishCasing.sentenceInitialFunctionWords] {
            XCTAssertTrue(list.allSatisfy { $0 == $0.lowercased() })
        }
    }

    func testCapitalizesLowercaseWordsAfterSentenceTerminators() {
        for (heard, expected) in [
            ("of the other images. and the canvas UI", "of the other images. And the canvas UI"),
            ("does that make sense? really", "does that make sense? Really"),
            ("check the header. at the top", "check the header. At the top"),
            ("keep the fallback. for safety", "keep the fallback. For safety"),
            ("ship the patch. when it passes", "ship the patch. When it passes"),
            ("did that fail? too", "did that fail? Too"),
            ("great job! don't touch it", "great job! Don't touch it"),
            ("it passed. it's green now.", "it passed. It's green now."),
            ("first line.\nsecond line.", "first line.\nSecond line."),
            (#"he said "stop." then left"#, #"he said "stop." Then left"#),
        ] {
            XCTAssertEqual(apply(heard), expected, heard)
            XCTAssertEqual(apply(expected), expected, expected)
        }
    }

    func testSentenceCapitalizerSkipsAbbreviationsEllipsesBrandsPathsAndCode() {
        for untouched in [
            "Use e.g. foo and i.e. bar.",
            "Bring apples, pears, etc. and oranges.",
            "Compare a vs. b and c v. d.",
            "Ask Dr. smith and Mr. jones or Ms. lee and Prof. clark.",
            "Meet at 10 a.m. tomorrow or 2 p.m. on Friday.",
            "Check Fig. two, No. five, approx. ten, Dept. six, Inc. and Ltd. or Corp. filings.",
            "Born in Jan. or Feb. or Sept. or Dec. last year.",
            "Wait... and then check again.",
            "Hmm\u{2026} maybe tomorrow.",
            "Check version 1. iOS is ready.",
            "Ship the build. macOS stays fast.",
            "Test the client. gRPC and eBay work.",
            "Inspect foo.rs bar and baz.ts qux.",
            "Done. foo.rs is clean.",
            "Done. example.com/case is live.",
            "Done. https://a.b/c works.",
            "Done. v2.3 shipped.",
            "Done. --flag works.",
            "Done. npm install passed.",
            "Done. git status is clean.",
            "1. first list item",
            "Run `done. and` now.",
        ] {
            XCTAssertEqual(apply(untouched), untouched, untouched)
        }
    }

    func testRecasesStandaloneEnglishPronounIAndContractionsSafely() {
        for (heard, expected) in [
            ("yeah i don't know", "yeah I don't know"),
            ("i didn't know that", "I didn't know that"),
            ("i'm sure i'll see what i've missed and i'd fix it", "I'm sure I'll see what I've missed and I'd fix it"),
            ("i\u{2019}m ready and i\u{2019}ll go", "I\u{2019}m ready and I\u{2019}ll go"),
            ("wait, am i muted?", "wait, am I muted?"),
            ("(i think so)", "(I think so)"),
        ] {
            XCTAssertEqual(apply(heard), expected, heard)
            XCTAssertEqual(apply(expected), expected, expected)
        }
        for untouched in [
            "for i in range", "let i = 0", "var i = 1", "int i = 0;", "const i = 2", "check arr[i] and matrix[i][j]",
            "pass -i to grep", "when i = 0 or i == 1 or i < 10 or i > 0", "increment i++ or i-- or i += 1",
            "open a/i/b and foo.i", "check `i` and `for i in xs`", "char 'i' in ASCII",
            "(i) first clause, (ii) second clause", "i. first roman item", "object { i: 0 }", "say i'",
        ] {
            XCTAssertEqual(apply(untouched), untouched, untouched)
        }
    }

    func testLowercasesMidSentenceStrayContinuationCapitals() {
        for (heard, expected) in [
            ("could be nicer And sort of clean", "could be nicer and sort of clean"),
            ("slopped up With agents today", "slopped up with agents today"),
            ("swarms and Just wanted to check", "swarms and just wanted to check"),
            ("plan for Maybe you can help", "plan for maybe you can help"),
            ("talking About OpenCode With the team", "talking about OpenCode with the team"),
            ("I Just wanted to ask", "I just wanted to ask"),
            ("done. and Just wanted to check With them", "done. And just wanted to check with them"),
        ] {
            XCTAssertEqual(apply(heard), expected, heard)
            XCTAssertEqual(apply(expected), expected, expected)
        }
        for untouched in [
            "that for them Are we supposed to wait",
            "check the math Do we use floats",
            "bugs or issues Is anyone looking",
            "nothing in here There's an extra file",
            "look at this What do you think",
            "we ship on Monday with OpenCode",
            "watched Gone With the Wind yesterday",
            "built on Ruby On Rails today",
            "watched In Bruges last night",
            "read Into the Wild on vacation",
            "Note: With this flag enabled it passes",
        ] {
            XCTAssertEqual(apply(untouched), untouched, untouched)
        }
        XCTAssertEqual(apply("run Just build in the repo", terms: ["Just"]), "run Just build in the repo")
    }

    func testNonEnglishAndAutoLanguagesAreNeverModified() {
        let sample = "dimmi i nomi. e poi And vai"
        for language in ["it", "it-IT", "es", "de", "fr", "pt-BR", "zh-CN", "auto", ""] {
            XCTAssertEqual(apply(sample, language), sample, language)
        }
    }
}

final class PairedQuotesTests: XCTestCase {
    func testQuoteUnquoteBecomesQuotationMarks() {
        XCTAssertEqual(PairedQuotes.apply("He said quote hello unquote."), "He said \"hello\".")
        XCTAssertEqual(PairedQuotes.apply("Quote, something, unquote, and more"), "\"something\", and more")
        for text in ["Can I get a quote for this", "quote unquote experts", "an unquote alone",
                     "quotes and quoted text unquoted"] {
            XCTAssertEqual(PairedQuotes.apply(text), text)
        }
    }

    func testPairedQuotesAreBoundedAndLeaveOtherCommandsLiteral() {
        for (raw, want) in [
            ("quote weekly sync unquote", "\"weekly sync\""),
            ("They said quote, check the parser. Unquote.", "They said \"check the parser.\""),
            ("quote: Parser ready end quote.", "\"Parser ready\"."),
            ("quote, Parser ready, unquote,", "\"Parser ready\","),
            ("quote Parser ready. end quote.", "\"Parser ready.\""),
            ("quote are you ready? End quote.", "\"are you ready?\""),
            ("quote stop! Unquote.", "\"stop!\""),
            ("Quote weekly sync end quote.", "\"weekly sync\"."),
            ("quote new line period unquote", "\"new line period\""),
            ("new line quote hello unquote period", "new line \"hello\" period"),
        ] {
            XCTAssertEqual(PairedQuotes.apply(raw), want, raw)
        }
        for raw in [
            "Give me a quote before the end quote please",
            "self-quote hello unquote",
            "single-quote foo unquote",
            "Send me a quote. Don't unquote that string.",
            "quote hello\nworld unquote",
            "quote hello.\rEnd quote.",
            "quote hello end\rquote",
            "quote hello. A new sentence unquote",
            "quote",
            "quote unquote",
            "quote end quote",
            "new line period",
            "quote one two three four five six seven eight nine ten eleven twelve thirteen unquote",
        ] {
            XCTAssertEqual(PairedQuotes.apply(raw), raw, raw)
        }
        XCTAssertEqual(PairedQuotes.apply("quote one two three four five six seven eight nine ten eleven twelve unquote"),
                       "\"one two three four five six seven eight nine ten eleven twelve\"")
    }
}
