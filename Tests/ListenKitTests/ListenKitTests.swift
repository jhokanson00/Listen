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

    @Test func tracesProcessesToTheirApp() {
        #expect(MediaApps.appBundleID(forProcess: "com.google.Chrome.helper") == "com.google.Chrome")
        #expect(MediaApps.appBundleID(forProcess: "com.spotify.client") == "com.spotify.client")
        #expect(MediaApps.appBundleID(forProcess: "com.apple.WebKit.GPU") == nil)
        #expect(MediaApps.appBundleID(forProcess: "com.shure.motivmix") == nil)
        #expect(MediaApps.isBrowser(bundleID: "com.google.Chrome"))
        #expect(!MediaApps.isBrowser(bundleID: "com.spotify.client"))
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

    @Test func convertsSpokenCode() {
        #expect(Output.spokenCode("In auth dot Swift, the function") == "In auth.swift, the function")
        #expect(Output.spokenCode("Rename user underscore ID to account underscore ID") == "Rename user_ID to account_ID")
        #expect(Output.spokenCode("Open local host colon 3000 slash settings.") == "Open localhost:3000/settings.")
        #expect(Output.spokenCode("I'll dot the i's and cross the t's") == "I'll dot the i's and cross the t's")
    }

    @Test func convertsSpokenQuotes() {
        #expect(Output.spokenPunctuation("Sarah said, quote, we can ship Friday, end quote, so let's plan.")
            == "Sarah said, “we can ship Friday”, so let's plan.")
        #expect(Output.spokenPunctuation("That's a quote from the report.") == "That's a quote from the report.")
    }

    @Test func numbersIgnoreFormatting() {
        #expect(Output.tidy("The meeting is at 3:30 on March 5th, 2027.", transcript: "The meeting is at 330 on March 5th, 2027.") != nil)
        #expect(Output.tidy("Growth was 12.5% from 1,200,000 to 15 million.", transcript: "Growth was 12.5% from 1200000 to 15 million.") != nil)
        #expect(Output.tidy("The meeting is at 3:30 on March 5th.", transcript: "The meeting is at 330 on March 6th.") == nil)
    }

    @Test func dropsParaphrasedAndInventedBullets() {
        let said = "I need you to build a settings page with a toggle for notifications and keep it looking like the rest of the app."
        let reply = "Build a settings page with a toggle for notifications and keep it looking like the rest of the app.\n- Keep the app's appearance consistent."
        #expect(Output.tidy(reply, transcript: said)?.contains("- ") == false)
        let email = "Email Siobhan and Nguyen about the Kubernetes migration."
        #expect(Output.tidy(email + "\n- Include the migration details.", transcript: email) == email)
    }

    @Test func negativesInCorrectionPhrasesGoWithThem() {
        #expect(Output.tidy("The deadline is Friday.", transcript: "The deadline is Thursday, sorry, not Thursday, Friday.") != nil)
        #expect(Output.tidy("Let's meet on Friday at 2.", transcript: "Let's meet on Thursday. Uh, no, wait, Friday at 2.") != nil)
        #expect(Output.tidy("I don't think we need a flat price. Hourly is enough for now.",
                            transcript: "No, I don't think we need a flat price. I mean, hourly is enough for now.") == nil)
        #expect(Output.sentenceCase("Should it change? yes, to that. e") == "Should it change? Yes, to that. E")
    }

    @Test func rejectsCopiedExampleContent() {
        let said = "I put this in as a default because it's what worked for me. But I might invoice hourly and another coach might invoice by package."
        #expect(Output.tidy("I put this in as a default because it's what worked for me. But my neighbor grows beans and tomatoes.", transcript: said) == nil)
        #expect(Output.tidy("I put this in as a default because it worked for me. But I might invoice hourly and another coach by package.", transcript: said) != nil)
    }

    @Test func allowsQuestionMarkOnQuestionWording() {
        #expect(Output.tidy("Is the ICF credential in General settings the right place for it? Maybe it is.",
                            transcript: "Is the ICF credential in general settings the right place for it. Maybe it is.") != nil)
        #expect(Output.tidy("Is the server down?", transcript: "I wonder if the server is down.") == nil)
    }

    @Test func splitsSpokenNumbers() {
        let said = "To answer your question, number one, should it change? Yes, to that for number two. No, hourly is enough, and for number three, let's do one count."
        let numbered = Output.numberedItems(said)
        #expect(numbered?.intro == "To answer your question")
        #expect(numbered?.items == ["should it change? Yes, to that", "No, hourly is enough", "let's do one count."])
        #expect(Output.numberedItems("I have number one fan mail and number three seats") == nil)
        #expect(Output.numberedItems("Number one, fix it.") == nil)
        #expect(Output.numberedList(intro: "To answer your question,", items: ["Yes.", "No."])
            == "To answer your question:\n1. Yes.\n2. No.")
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

    @Test func allowsIndirectQuestions() {
        let said = "I'm wondering, have we set things in place to make page loads as fast as they can be?"
        #expect(Output.tidy("I'm wondering if we have set things in place to make page loads as fast as they can be.", transcript: said) != nil)
        #expect(Output.tidy("The capital of France is Paris.", transcript: "What is the capital of France?") == nil)
    }

    @Test func negativesInAbandonedFragmentsMayGo() {
        let said = "It shows all the clients, not the, just the mo, like not the active ones."
        #expect(Output.tidy("It shows all the clients, not only the active ones.", transcript: said) != nil)
        #expect(Output.tidy("Don't include the appendix.", transcript: "Don't not include the appendix.") == nil)
        #expect(Output.tidy("I said no.", transcript: "I said probably.") == nil)
    }

    @Test func rejectsInventedNames() {
        #expect(Output.tidy("Hi Tom,\n\nOkay, that sounds great.", transcript: "Okay, that sounds great.") == nil)
        #expect(Output.tidy("Thanks, Sarah. The plan works.", transcript: "thanks sarah the plan works") != nil)
        #expect(Output.tidy("I think the Swift build works.", transcript: "I think the swift build works") != nil)
        #expect(Style.automatic(forBundleID: "com.dearnode.orbit") == .clean)
    }

    @Test func collapsesStutters() {
        #expect(Output.basic("it just generally the, the, the site loads slowly") == "It just generally the site loads slowly")
        #expect(Output.basic("the, the site", keepFillers: true) == "The, the site")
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
