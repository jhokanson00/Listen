import Testing
@testable import ListenKit

@Suite struct StyleTests {
    @Test func picksStyleFromApp() {
        #expect(Style.automatic(forBundleID: "com.anthropic.claudefordesktop") == .prompt)
        #expect(Style.automatic(forBundleID: "com.googlecode.iterm2") == .prompt)
        #expect(Style.automatic(forBundleID: "com.tinyspeck.slackmacgap") == .message)
        #expect(Style.automatic(forBundleID: "com.apple.mail") == .email)
        #expect(Style.automatic(forBundleID: "com.apple.Notes") == .clean)
        #expect(Style.automatic(forBundleID: nil) == .clean)
    }

    @Test func rawHasNoInstructions() {
        #expect(Instructions.forStyle(.raw) == nil)
        #expect(Instructions.forStyle(.prompt) != nil)
    }
}

@Suite struct MediaAppsTests {
    @Test func recognisesPlayersNotAudioTools() {
        #expect(MediaApps.isMedia(bundleID: "com.google.Chrome.helper"))
        #expect(MediaApps.isMedia(bundleID: "com.spotify.client"))
        #expect(MediaApps.isMedia(bundleID: "com.apple.WebKit.GPU"))
        #expect(!MediaApps.isMedia(bundleID: "com.shure.motivmix"))
        #expect(!MediaApps.isMedia(bundleID: "com.jacobhokanson.SoloVolume"))
        #expect(!MediaApps.isMedia(bundleID: "us.zoom.xos"))
        #expect(!MediaApps.isMedia(bundleID: "com.apple.musicrecognition"))
        #expect(!MediaApps.isMedia(bundleID: nil))
    }
}

@Suite struct ScreenTermsTests {
    @Test func keepsDistinctiveWords() {
        let screen = """
            The AuthManager crashed in auth.swift:42 with token_expired.
            Error: JSON decode failed. See https://example.com/x or mail me@x.com
            This is fine. Sarah merged the my-repo branch for v2 yesterday.
            """
        let terms = ScreenTerms.extract(from: [screen])
        for expected in ["AuthManager", "auth.swift", "token_expired", "JSON", "Sarah", "my-repo", "v2"] {
            #expect(terms.contains(expected), "missing \(expected)")
        }
        for unexpected in ["The", "Error", "This", "fine", "crashed", "https", "me@x.com", "42"] {
            #expect(!terms.contains(unexpected), "kept \(unexpected)")
        }
    }

    @Test func ranksByFrequencyAndLimits() {
        let terms = ScreenTerms.extract(from: ["fooBar bazQux bazQux", "bazQux fooBar zipZap"], limit: 2)
        #expect(terms == ["bazQux", "fooBar"])
    }
}

@Suite struct OutputTests {
    @Test func stripsPreambleAndQuotes() {
        let said = "um so can you fix the login bug"
        #expect(Output.tidy("Here is the rewritten text:\nFix the login bug.", transcript: said) == "Fix the login bug.")
        #expect(Output.tidy("\"Fix the login bug.\"", transcript: said) == "Fix the login bug.")
        #expect(Output.tidy("<transcript>Fix the login bug.</transcript>", transcript: said) == "Fix the login bug.")
    }

    @Test func rejectsRefusalsAndAnswers() {
        let said = "what's the capital of France"
        #expect(Output.tidy("I'm sorry, I can't help with that.", transcript: said) == nil)
        #expect(Output.tidy("", transcript: said) == nil)
        let essay = Array(repeating: "Paris is the capital and largest city of France.", count: 10).joined(separator: " ")
        #expect(Output.tidy(essay, transcript: said) == nil)
    }

    @Test func rejectsChangedMeaning() {
        let mused = "So I was wondering whether the build is broken, but I checked and it's fine."
        #expect(Output.tidy("Is the build broken?", transcript: mused) == nil)
        let long = "I am using Listen for the first time. I need to see what happens. I'm just trying to think if I have any instructions for you, but I don't think I do."
        #expect(Output.tidy("I need to see what happens.", transcript: long) == nil)
    }

    @Test func rejectsDroppedNumbers() {
        let said = "Um, what if I'm looking at, like I've got 3 screens. What if I'm looking at one of the screens with the issue?"
        #expect(Output.tidy("What if I'm looking at one of the screens with the issue?", transcript: said) == nil)
        #expect(Output.tidy("I've got 3 screens. What if I'm looking at the one with the issue?", transcript: said) != nil)
    }

    @Test func keepsRefusalTheSpeakerSaid() {
        let said = "I'm sorry I can't make it tonight"
        #expect(Output.tidy("I'm sorry, I can't make it tonight.", transcript: said) == "I'm sorry, I can't make it tonight.")
    }

    @Test func attachesSelectionVerbatim() {
        #expect(Output.attach(selection: nil, to: "Fix this.") == "Fix this.")
        #expect(Output.attach(selection: "  ", to: "Fix this.") == "Fix this.")
        #expect(Output.attach(selection: "TypeError: x", to: "Fix this.") == "Fix this.\n\n```\nTypeError: x\n```")
        #expect(Output.attach(selection: "```a```", to: "Fix.").contains("~~~~\n```a```\n~~~~"))
    }

    @Test func spacesAfterPreviousText() {
        #expect(Output.spaced("Next one.", after: ".") == " Next one.")
        #expect(Output.spaced("Next one.", after: "d") == " Next one.")
        #expect(Output.spaced("Next one.", after: " ") == "Next one.")
        #expect(Output.spaced("Next one.", after: "\n") == "Next one.")
        #expect(Output.spaced("Next one.", after: nil) == "Next one.")
        #expect(Output.spaced("Next one.", after: "(") == "Next one.")
        #expect(Output.spaced(", and more", after: "d") == ", and more")
    }

    @Test func basicCapitalizes() {
        #expect(Output.basic("  hello there ") == "Hello there")
        #expect(Output.basic("") == "")
    }

    @Test func dropsBulletsNobodySaid() {
        let said = "Write me a function that reverses a string and keep it under ten lines."
        let reply = "Write a function that reverses a string.  \n- No filler words.  \n- Keep it under ten lines."
        #expect(Output.tidy(reply, transcript: said) == "Write a function that reverses a string.\n- Keep it under ten lines.")
    }

    @Test func dropsRepeatedBullets() {
        let said = "I want a menu bar app that shows CPU usage and uses SwiftUI, and it should be fast"
        let reply = "Create a menu bar app using SwiftUI that shows CPU usage.\n- Use SwiftUI.\n- Make it fast."
        #expect(Output.tidy(reply, transcript: said) == "Create a menu bar app using SwiftUI that shows CPU usage.\n- Make it fast.")
    }

    @Test func respellsVocabulary() {
        let terms = ["SwiftUI", "auth.swift", "Claude Code"]
        #expect(Output.applyVocabulary(terms, to: "use swiftui in Auth.swift with claude code")
            == "use SwiftUI in auth.swift with Claude Code")
        #expect(Output.applyVocabulary(terms, to: "swiftuikit stays") == "swiftuikit stays")
    }

    @Test func parsesVocabulary() {
        #expect(Vocabulary.parse("SwiftUI\n swiftui , Claude Code,,\n\nPane") == ["SwiftUI", "Claude Code", "Pane"])
    }
}
