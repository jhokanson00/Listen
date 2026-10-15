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

    @Test func correctionsMayDropTheirNegative() {
        #expect(Output.tidy("The meeting is on Wednesday.", transcript: "The meeting is on Tuesday, no, Wednesday.") != nil)
        #expect(Output.tidy("Turn the alerts off.", transcript: "Turn the alerts on, no, off.") != nil)
        #expect(Output.tidy("I do want the dark mode.", transcript: "I don't, I mean, I do want the dark mode.") != nil)
        #expect(Output.tidy("I can come on Friday.", transcript: "I can't, I mean I can come on Friday.") != nil)
        #expect(Output.tidy("The meeting is on Tuesday.", transcript: "The meeting is on Monday. No. Wait. Tuesday.") != nil)
        #expect(Output.tidy("Set the limit to 60.", transcript: "Set the limit to 50, no, 60.") != nil)
        #expect(Output.tidy("The red one.", transcript: "the blue one, not that, the red one") != nil)
        #expect(Output.tidy("Put it in the garage.", transcript: "Put it in the kitchen, no, in the garage.") != nil)
        #expect(Output.tidy("Send it to the whole company.",
                            transcript: "Send it to the design team, no, to the whole company.") != nil)
        #expect(Output.tidy("Set the limit to 60.", transcript: "Set the limit to fifty, no, sixty.") != nil)
        #expect(Output.tidy("Set the limit to sixty.", transcript: "Set the limit to fifty, no, sixty.") != nil)
        #expect(Output.tidy("Let's meet on Friday.", transcript: "Let's meet on Thursday, no, wait, Friday.") != nil)
        // The value that was replaced, or a second negative, may not go with it.
        #expect(Output.tidy("Turn the alerts on.", transcript: "Turn the alerts on, no, off.") == nil)
        #expect(Output.tidy("I can come on Friday.", transcript: "I can't, I mean I can't come on Friday.") == nil)
        #expect(Output.tidy("Put it in the kitchen.", transcript: "Put it in the kitchen, no, in the garage.") == nil)
        #expect(Output.tidy("Send it to the design team.",
                            transcript: "Send it to the design team, no, to the whole company.") == nil)
        #expect(Output.tidy("Set the limit to 50.", transcript: "Set the limit to 50, no, 60.") == nil)
        #expect(Output.tidy("Set the limit to fifty.", transcript: "Set the limit to fifty, no, sixty.") == nil)
        #expect(Output.tidy("Turn the alerts off.", transcript: "Turn the alerts off, no, on.") == nil)
    }

    @Test func emphaticActuallyKeepsTheNegative() {
        // "actually" with nothing taken back is emphasis: the negative is meant.
        #expect(Output.tidy("I have, actually.", transcript: "I haven't, actually.") == nil)
        #expect(Output.tidy("That's actually what I meant.", transcript: "That's not, actually, what I meant.") == nil)
        #expect(Output.tidy("I actually think we need it.", transcript: "I don't, actually, think we need it.") == nil)
        // Taken back by its own positive, the negative goes with the correction.
        #expect(Output.tidy("I can make it on Friday.", transcript: "I can't, actually, I can make it on Friday.") != nil)
        #expect(Output.tidy("It is ready to ship.", transcript: "It's not, I mean, it is ready to ship.") != nil)
        #expect(Output.tidy("It is broken.", transcript: "It isn't, I mean, it is broken.") != nil)
        #expect(Output.tidy("It is working.", transcript: "It's not, I mean, it is not working.") == nil)
    }

    @Test func realNegativesAreNotCorrections() {
        // Faithful rewrites keep the negative and are accepted.
        #expect(Output.tidy("It's not that hard, so we can ship it today.", transcript: "it's not that hard so we can ship it today") != nil)
        #expect(Output.tidy("I'm not that worried about the deadline.", transcript: "I'm not that worried about the deadline") != nil)
        #expect(Output.tidy("Check whether or not that flag is set.", transcript: "check whether or not that flag is set") != nil)
        #expect(Output.tidy("Actually, no one replied to the invite.", transcript: "actually no one replied to the invite") != nil)
        #expect(Output.tidy("There is no wait time at the clinic.", transcript: "there is no wait time at the clinic") != nil)
        #expect(Output.tidy("I'm sorry, not angry, about the delay.", transcript: "I'm sorry not angry about the delay") != nil)
        // Dropping it flips the meaning.
        #expect(Output.tidy("The export is that bad, so we can ship it on Friday with the fix.",
                            transcript: "the export is not that bad so we can ship it on Friday with the fix") == nil)
        #expect(Output.tidy("Actually, everyone replied to the invite.", transcript: "actually no one replied to the invite") == nil)
        #expect(Output.tidy("There is wait time at the clinic.", transcript: "there is no wait time at the clinic") == nil)
    }

    @Test func keepsMeantNegatives() {
        // A negative before a finished phrase and a pause is meant, not abandoned.
        #expect(Output.tidy("Merge it, the tests are failing.", transcript: "Don't merge it, the tests are failing.") == nil)
        #expect(Output.tidy("It's working, so restart the server.", transcript: "It's not working, so restart the server.") == nil)
        #expect(Output.tidy("We need it, just the database.", transcript: "We don't need it, just the database.") == nil)
        #expect(Output.tidy("I can reproduce it, can you send the logs?", transcript: "I can't reproduce it, can you send the logs?") == nil)
        #expect(Output.tidy("Do that, it breaks the build.", transcript: "Don't do that, it breaks the build.") == nil)
        // A correction's negative is counted once, so another negative can't go with it.
        #expect(Output.tidy("Ship it on Friday and skip the tests.",
                            transcript: "Ship it on Thursday, no wait, Friday, and don't skip the tests.") == nil)
        #expect(Output.tidy("The deadline is Friday and you can be late.",
                            transcript: "The deadline is Thursday, sorry, not Thursday, Friday, and you can't be late.") == nil)
        #expect(Output.abandonedNegations("It shows all the clients, not the, just the mo, like not the active ones.") == 1)
        // "her", "his", "to" and "of" can end a finished phrase, so the negative before them is meant.
        #expect(Output.tidy("Call her, she's busy.", transcript: "Don't call her, she's busy.") == nil)
        #expect(Output.tidy("I told her, she found out on her own.", transcript: "I didn't tell her, she found out on her own.") == nil)
        #expect(Output.tidy("I want to, but I will.", transcript: "I don't want to, but I will.") == nil)
        #expect(Output.tidy("We're going to, the budget is gone.", transcript: "We're not going to, the budget is gone.") == nil)
        #expect(Output.tidy("You need to, it's fine.", transcript: "You don't need to, it's fine.") == nil)
        #expect(Output.tidy("It's his, it's mine.", transcript: "It's not his, it's mine.") == nil)
        #expect(Output.abandonedNegations("I don't want the, I want a new one.") == 1)
    }

    @Test func countsEveryKindOfNegative() {
        #expect(Output.tidy("All of them work on Safari.", transcript: "none of them work on safari") == nil)
        #expect(Output.tidy("Ship it with the tests.", transcript: "ship it without the tests") == nil)
        #expect(Output.tidy("Yes, that is fine.", transcript: "nope, that is fine") == nil)
        #expect(Output.tidy("No, let's not do that.", transcript: "nah, let's not do that") != nil)
        #expect(Output.tidy("No tests pass on the build server.", transcript: "none of the tests pass on the build server") != nil)
        #expect(Output.tidy("Mark the old migrations as deprecated without deleting them.",
                            transcript: "don't delete the old migrations, just mark them as deprecated") != nil)
    }

    @Test func rejectsCopiedExampleContent() {
        let said = "I put this in as a default because it's what worked for me. But I might invoice hourly and another coach might invoice by package."
        #expect(Output.tidy("I put this in as a default because it's what worked for me. But my neighbor grows beans and tomatoes.", transcript: said) == nil)
        #expect(Output.tidy("I put this in as a default because it worked for me. But I might invoice hourly and another coach by package.", transcript: said) != nil)
    }

    @Test func commonWordsInExamplesAreNotBorrowed() {
        // The Prompt example's own shape ("…; I think X is the cause") uses common words.
        #expect(Output.tidy("The sidebar flickers when I resize the window quickly. Fix that; I think the animation is the cause.",
                            transcript: "the sidebar flickers whenever I resize the window quickly I think it's the animation can you fix that please") != nil)
        #expect(Output.borrowedFromExamples("The app crashes when I open Settings. Find out why and fix it; I think the network code is the cause.",
                                            transcript: "the app crashes whenever I open settings can you look at it I think it's the network code") == [])
        let examples = Instructions.examples.lowercased()
        for word in Instructions.exampleWords { #expect(examples.contains(word), "\(word) is in no example") }
    }

    @Test func allowsQuestionMarkOnQuestionWording() {
        #expect(Output.tidy("Is the ICF credential in General settings the right place for it? Maybe it is.",
                            transcript: "Is the ICF credential in general settings the right place for it. Maybe it is.") != nil)
        #expect(Output.tidy("Is the server down?", transcript: "I wonder if the server is down.") == nil)
        #expect(Output.tidy("So, should we ship it today?", transcript: "So should we ship it today.") != nil)
        #expect(Output.tidy("What time does the store close?", transcript: "what time does the store close") != nil)
        #expect(Output.tidy("I was going to ask, do you know if the store is open on Sundays?",
                            transcript: "I was going to ask, do you know if the store is open on Sundays.") != nil)
        // "how" and "what kind of" questions, spelled-out contractions and can/could.
        #expect(Output.tidy("How hard would it be to add dark mode?", transcript: "How hard would it be to add dark mode.") != nil)
        #expect(Output.tidy("How big is the file?", transcript: "How big is the file.") != nil)
        #expect(Output.tidy("What kind of tests do we need?", transcript: "What kind of tests do we need.") != nil)
        #expect(Output.tidy("What's the status?", transcript: "What is the status.") != nil)
        #expect(Output.tidy("Could you check the logs?", transcript: "Can you check the logs.") != nil)
        #expect(Output.tidy("Do the tests pass on main?", transcript: "Do the tests pass on main.") != nil)
        #expect(Output.tidy("Have the builds finished?", transcript: "Have the builds finished.") != nil)
        #expect(Output.tidy("Does it work on Safari?", transcript: "Does it work on Safari.") != nil)
    }

    @Test func questionMarkOnlyWhereAQuestionWasWorded() {
        // A question-like sentence elsewhere doesn't let a statement become a question.
        #expect(Output.tidy("Is the cache stale? Don't touch the database.", transcript: "The cache is stale. Don't touch the database.") == nil)
        #expect(Output.tidy("Do the tests pass on main? Do it now.", transcript: "The tests pass on main. Do it now.") == nil)
        #expect(Output.tidy("When the build finishes, should I deploy it?", transcript: "When the build finishes, deploy it.") == nil)
        #expect(Output.tidy("What a mess. Is the server down?", transcript: "What a mess. The server is down.") == nil)
        #expect(Output.tidy("When I use Listen for the first time, I need to see what happens. Do I have any instructions for you? I don't think I do.",
                            transcript: "When I use Listen for the first time, I need to see what happens. I'm just trying to think if I have any instructions for you, but I don't think I do.") == nil)
        // One question-worded sentence covers one "?".
        #expect(Output.tidy("Is it ready? Is it tested?", transcript: "Is it ready. It is tested.") == nil)
        // Instructions that open like a question stay instructions.
        #expect(Output.tidy("Do it now?", transcript: "Do it now.") == nil)
        #expect(Output.tidy("Do not change the API?", transcript: "Do not change the API.") == nil)
        #expect(Output.tidy("Have a look at the logs?", transcript: "Have a look at the logs.") == nil)
        #expect(Output.tidy("Do the migration first?", transcript: "Do the migration first.") == nil)
        #expect(Output.tidy("If it fails, do it again?", transcript: "If it fails, do it again.") == nil)
        #expect(Output.tidy("Have the team review it?", transcript: "Have the team review it.") == nil)
        #expect(Output.tidy("What we need is more tests?", transcript: "What we need is more tests.") == nil)
        #expect(Output.tidy("How we do it matters?", transcript: "How we do it matters.") == nil)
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

    @Test func leavesOrdinaryNumbersAlone() {
        for said in [
            "My number one priority is speed and my number two priority is cost.",
            "The number one reason is cost, and the number two reason is speed.",
            "I'm your number one fan and she's your number two fan.",
            "Take the number 1 train, then switch to the number 2 train.",
            "Press number one for sales and number two for support.",
            "Fix issue #1 in the parser and issue #2 in the UI.",
            "Version number 1.5 and number 2.0 are out.",
            "Bug number one is the crash on launch and bug number two is the slow sync.",
            "PR #1 fixes the crash and PR #2 adds the tests.",
            "We're the number one app in the store and number two is far behind.",
            "Option number one is cheaper, option number two is faster.",
        ] {
            #expect(Output.numberedItems(said) == nil, "split: \(said)")
        }
        #expect(Output.numberedItems("#1, yes. #2, no.")?.items == ["yes.", "no."])
    }

    @Test func answersBeforeTheirNumbersAreNotSplit() {
        for said in [
            "Yes for number one and no for number two, I'll explain tomorrow.",
            "Yes for number one, no for number two, and maybe for number three, but ask Tom first.",
            "The login is slow, that's number one, the logout fails, that's number two, and both need fixing.",
            "Yes to number one and no to number two. Thanks.",
            "Yes, for number one, and no for number two, I'll explain tomorrow.",
        ] {
            #expect(Output.numberedItems(said) == nil, "split: \(said)")
        }
    }

    @Test func numberedAnswersReadCleanly() {
        // "is" after the number belongs to the marker.
        #expect(Output.numberedItems("Number one is yes. Number two is no.")?.items == ["yes.", "no."])
        // Lead-ins to the next number stay out of the item before it.
        #expect(Output.numberedItems("As for number one, yes. As for number two, no.") == .init(intro: "", items: ["yes.", "no."]))
        #expect(Output.numberedItems("Number one, the login is slow. Moving on to number two, the logout fails.")?.items
            == ["the login is slow.", "the logout fails."])
        #expect(Output.numberedItems("Number one, yes. Then number two, no.")?.items == ["yes.", "no."])
        #expect(Output.numberedItems("Number one, yes. Next, number two, no.")?.items == ["yes.", "no."])
        // A transition word mid-clause is the speaker's ("for now").
        #expect(Output.numberedItems("Number one, yes. Number two, hourly is enough for now, and for number three, one count.")?.items
            == ["yes.", "hourly is enough for now", "one count."])
        // Filler is no heading, and a lead that asks keeps its own mark.
        #expect(Output.numberedItems("Okay, number one, yes. Number two, no.") == .init(intro: "", items: ["yes.", "no."]))
        #expect(Output.numberedItems("So number one, the login is slow. Number two, the logo is blurry.")?.intro == "")
        #expect(Output.numberedList(intro: "Did you see my questions?", items: ["Yes.", "No."])
            == "Did you see my questions?\n1. Yes.\n2. No.")
        #expect(Output.numberedList(intro: "Great questions!", items: ["Yes."]) == "Great questions!\n1. Yes.")
        // A list inside a spoken quote is what someone else said.
        #expect(Output.numberedItems(Output.spokenPunctuation(
            "He said quote number one, ship it, number two, test it end quote and then left.")) == nil)
    }

    @Test func emailAnswersKeepGreetingAndSignOffApart() {
        let numbered = Output.numberedItems("Hi Sarah, to answer your questions, number one, yes, number two, no. Thanks, Jacob")!
        let frame = Output.emailFrame(numbered)
        #expect(frame.greeting == "Hi Sarah,")
        #expect(frame.numbered == .init(intro: "to answer your questions", items: ["yes", "no."]))
        #expect(frame.signOff == "Thanks,\nJacob")
        // An answer that ends with thanks stays in its item.
        let thanks = Output.numberedItems("Number one, yes. Number two, no, thanks Jacob.")!
        #expect(Output.emailFrame(thanks).signOff == nil)
        #expect(Output.emailFrame(thanks).numbered == thanks)
    }

    @Test func sentenceCaseLeavesFilesAndNamesAlone() {
        #expect(Output.sentenceCase("Should it change? yes, to that. e") == "Should it change? Yes, to that. E")
        #expect(Output.sentenceCase("fix auth.swift.") == "Fix auth.swift.")
        #expect(Output.sentenceCase("update the readme.md and check example.com.") == "Update the readme.md and check example.com.")
        #expect(Output.sentenceCase("rename it to config.json and open example.com, e.g. now")
            == "Rename it to config.json and open example.com, e.g. now")
        #expect(Output.sentenceCase("iOS crashes on launch.") == "iOS crashes on launch.")
        #expect(Output.sentenceCase("macOS works, e.g. on my iMac") == "macOS works, e.g. on my iMac")
        #expect(Output.sentenceCase("at 3 p.m. tomorrow") == "At 3 p.m. tomorrow")
        #expect(Output.sentenceCase("done.\" next") == "Done.\" Next")
        // A file name or domain at the end of a sentence still ends it.
        #expect(Output.sentenceCase("fix auth.swift. then retry") == "Fix auth.swift. Then retry")
        #expect(Output.sentenceCase("open example.com. it loads") == "Open example.com. It loads")
        #expect(Output.sentenceCase("we met in the U.S. last year") == "We met in the U.S. last year")
        #expect(Output.sentenceCase("her Ph.D. thesis is long") == "Her Ph.D. thesis is long")
        // Text the model wrote keeps its own start.
        #expect(Output.sentenceCase("npm install fails. then retry", capitalizingFirst: false) == "npm install fails. Then retry")
        #expect(Output.basic("iOS crashes on launch") == "iOS crashes on launch")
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
        // A name on its own line, as a sign-off or greeting, must have been said.
        let said = "thanks for the update the numbers look fine so go ahead"
        #expect(Output.tidy("Thanks for the update. The numbers look fine, so go ahead.\n\nBest,\nJacob", transcript: said) == nil)
        #expect(Output.tidy("Thanks for the update. The numbers look fine, so go ahead.\n\nThanks,\nTom", transcript: said) == nil)
        #expect(Output.tidy("Tom,\n\nThanks for the update. The numbers look fine, so go ahead.", transcript: said) == nil)
        #expect(Output.inventedNames(in: "Hi Sarah,\n\nTom sent the numbers.", transcript: "hi sarah someone sent the numbers") == ["Tom"])
        // Said, they stand, and so does a sign-off word the speaker didn't say.
        #expect(Output.tidy("Hi Tom,\n\nThe numbers look good, so let's go ahead.\n\nBest,\nJacob",
                            transcript: "hi tom the numbers look good so let's go ahead best jacob") != nil)
        #expect(Output.tidy("The numbers look good, so let's go ahead.\n\nCheers,\nJacob",
                            transcript: "the numbers look good so let's go ahead thanks jacob") != nil)
        #expect(Output.tidy("Thanks, Sarah. The plan works.", transcript: "thanks sarah the plan works") != nil)
        #expect(Output.tidy("I think the Swift build works.", transcript: "I think the swift build works") != nil)
        #expect(Style.automatic(forBundleID: "com.dearnode.orbit") == .clean)
    }

    @Test func acceptsJoinedAndRespelledNames() {
        #expect(Output.tidy("Rewrite the settings view in SwiftUI.", transcript: "rewrite the settings view in swift UI") != nil)
        #expect(Output.tidy("Push the branch to GitHub and open a pull request.",
                            transcript: "push the branch to git hub and open a pull request") != nil)
        #expect(Output.tidy("The JavaScript bundle is too big.", transcript: "the java script bundle is too big") != nil)
        #expect(Output.tidy("The Wi-Fi drops every hour.", transcript: "the wifi drops every hour") != nil)
        #expect(Output.tidy("Tomorrow I’m going to update the readme.", transcript: "tomorrow I am going to update the readme") != nil)
        #expect(Output.tidy("In Sources/App/ContentView.swift, the isLoading flag never gets set back to false.",
                            transcript: "In sources/app/content view.swift, the is loading flag never gets set back to false.") != nil)
        #expect(Output.tidy("Hey team,\n\nThe meeting has moved to 3.", transcript: "hey team meeting moved to 3") != nil)
        // A name never said is still caught, even one hidden inside a word that was ("custom").
        #expect(Output.tidy("Hi Tom,\n\nThe custom field is broken.", transcript: "the custom field is broken") == nil)
    }

    @Test func collapsesStutters() {
        #expect(Output.basic("it just generally the, the, the site loads slowly") == "It just generally the site loads slowly")
        #expect(Output.basic("the, the site", keepFillers: true) == "The, the site")
        #expect(Output.basic("So, so the thing is") == "So the thing is")
        // Numbers are values, not stutters; emphasis and contractions stay.
        #expect(Output.basic("Set the padding to 16, 16, 8, 8.") == "Set the padding to 16, 16, 8, 8.")
        #expect(Output.basic("The scores were 10, 10, and 8.") == "The scores were 10, 10, and 8.")
        #expect(Output.basic("I know that, that's what I said.") == "I know that, that's what I said.")
        #expect(Output.basic("It's very, very slow.") == "It's very, very slow.")
    }

    @Test func repeatedNumbersMustAllSurvive() {
        #expect(Output.lostNumbers("16, 16, 8, 8", in: "16, 8") == ["16", "8"])
        #expect(Output.tidy("Set the padding to 16, 8.", transcript: "Set the padding to 16, 16, 8, 8.") == nil)
        #expect(Output.tidy("Set the padding to 16, 16, 8 and 8.", transcript: "Set the padding to 16, 16, 8, 8.") != nil)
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

    @Test func takenBackNegativeNeedsItsSubject() {
        // No subject before the restated verb: the negative is meant, and dropping it flips.
        #expect(Output.tidy("That's actually what is needed.", transcript: "That's not, actually, what is needed.") == nil)
        #expect(Output.tidy("That's what was agreed.", transcript: "That's not, I mean, what was agreed.") == nil)
        #expect(Output.tidy("I have, actually. Have you?", transcript: "I haven't, actually, have you?") == nil)
        #expect(Output.tidy("I do, actually. Do you?", transcript: "I don't, actually, do you?") == nil)
        #expect(Output.tidy("We actually do code reviews on Fridays.", transcript: "We don't, actually, do code reviews on Fridays.") == nil)
        #expect(Output.tidy("It is, actually, is it?", transcript: "It isn't, actually, is it?") == nil)
        // With its subject, the positive takes the negative back, contracted or not.
        #expect(Output.tidy("I do want the dark mode.", transcript: "I don't, I mean, I do want the dark mode.") != nil)
        #expect(Output.tidy("It's broken.", transcript: "It isn't, I mean, it's broken.") != nil)
        #expect(Output.tidy("It's ready.", transcript: "It's not, I mean, it's ready.") != nil)
    }

    @Test func restartedNegativeCountsOnce() {
        #expect(Output.tidy("I don't think so.", transcript: "I don't, I mean, I don't think so.") != nil)
        #expect(Output.tidy("It isn't ready yet.", transcript: "It's not, I mean, it isn't ready yet.") != nil)
        #expect(Output.tidy("I won't be there.", transcript: "I can't, I mean, I won't be there.") != nil)
        #expect(Output.tidy("It is not working.", transcript: "It's not, I mean, it is not working.") != nil)
        // One of the two is still meant.
        #expect(Output.tidy("I think so.", transcript: "I don't, I mean, I don't think so.") == nil)
        #expect(Output.tidy("It is working.", transcript: "It's not, I mean, it is not working.") == nil)
    }

    @Test func numberWordReplacementsAreValues() {
        #expect(Output.tidy("Set it to 25.", transcript: "Set it to twenty-five, no, twenty-six.") == nil)
        #expect(Output.tidy("Set it to 25.", transcript: "Set it to twenty five, no, twenty six.") == nil)
        #expect(Output.tidy("Raise the budget to $100.", transcript: "Raise the budget to a hundred, no, a thousand dollars.") == nil)
        #expect(Output.tidy("Order 5 boxes.", transcript: "Order five, no, fifty boxes.") == nil)
        #expect(Output.tidy("Set the timer for 30 minutes.", transcript: "Set the timer for thirty, no, three minutes.") == nil)
        #expect(Output.tidy("Give it 10 points.", transcript: "Give it ten, no, one point.") == nil)
        #expect(Output.tidy("Set it to twenty-five.", transcript: "Set it to twenty-five, no, twenty-six.") == nil)
        // The value said, in digits or words, or with the scale of the number it replaced.
        #expect(Output.tidy("Set it to 26.", transcript: "Set it to twenty-five, no, twenty-six.") != nil)
        #expect(Output.tidy("Set it to twenty-six.", transcript: "Set it to twenty-five, no, twenty-six.") != nil)
        #expect(Output.tidy("Raise the budget to $1,000.", transcript: "Raise the budget to a hundred, no, a thousand dollars.") != nil)
        #expect(Output.tidy("Give it one point.", transcript: "Give it ten, no, one point.") != nil)
        #expect(Output.tidy("The budget is 60,000.", transcript: "The budget is fifty thousand, sorry, sixty.") != nil)
        #expect(Output.tidy("The budget is $60,000.", transcript: "The budget is $50,000, sorry, sixty.") != nil)
        #expect(Output.spokenNumber(["one", "hundred", "and", "five"])?.value == 105)
        #expect(Output.spokenNumber(["a", "thousand", "dollars"])?.value == 1000)
        #expect(Output.spokenNumber(["dollars"]) == nil)
    }

    @Test func replacementsAfterOtherCorrectionWords() {
        #expect(Output.tidy("Let's meet on Thursday.", transcript: "Let's meet on Thursday, no, wait, Friday.") == nil)
        #expect(Output.tidy("Set the limit to 50.", transcript: "Set the limit to 50, no, wait, 60.") == nil)
        #expect(Output.tidy("Set the limit to 50.", transcript: "Set the limit to 50, sorry, 60.") == nil)
        #expect(Output.tidy("Meet me at the north entrance at 6.",
                            transcript: "Meet me at the north entrance, I mean the south entrance, at 6.") == nil)
        #expect(Output.tidy("Send it to Mark.", transcript: "Send it to Mark. Sorry, not Mark, Mike.") == nil)
        #expect(Output.tidy("The budget is 50,000.", transcript: "The budget is 50,000. Sorry, I mean 15,000.") == nil)
        #expect(Output.tidy("Let's meet on Thursday at 2.", transcript: "Let's meet on Thursday. No, wait, Friday at 2.") == nil)
        // The faithful versions.
        #expect(Output.tidy("Set the limit to 60.", transcript: "Set the limit to 50, sorry, 60.") != nil)
        #expect(Output.tidy("Meet me at the south entrance at 6.",
                            transcript: "Meet me at the north entrance, I mean the south entrance, at 6.") != nil)
        #expect(Output.tidy("Send it to Mike.", transcript: "Send it to Mark. Sorry, not Mark, Mike.") != nil)
        #expect(Output.tidy("The budget is 15,000.", transcript: "The budget is 50,000. Sorry, I mean 15,000.") != nil)
        #expect(Output.tidy("Let's meet on Friday at 2.", transcript: "Let's meet on Thursday. No, wait, Friday at 2.") != nil)
        // "No," or "I mean," opening a sentence is an answer or a filler, not a correction.
        #expect(Output.keepsReplacements("We should wait.", transcript: "No, I don't think so. We should wait."))
        #expect(Output.keepsReplacements("I missed the call.", transcript: "Sorry, I missed the call."))
        #expect(Output.tidy("We could hire someone if we had the budget.",
                            transcript: "We could, I mean, if we had the budget, we could hire someone.") != nil)
    }

    @Test func replacementWordSkipsPronounsAndFiller() {
        #expect(Output.tidy("Let's use MySQL.", transcript: "Let's use Postgres, no, I mean MySQL.") != nil)
        #expect(Output.tidy("The meeting is Wednesday.", transcript: "The meeting is Tuesday, no, it's Wednesday.") != nil)
        #expect(Output.tidy("Send it Tuesday.", transcript: "Send it Monday, no, let's do Tuesday.") != nil)
        #expect(Output.tidy("Use the red one.", transcript: "Use the blue one, no, that's wrong, the red one.") != nil)
        #expect(Output.tidy("Send it to the team only.", transcript: "Send it to everyone, no, just the team.") != nil)
        #expect(Output.tidy("Let's use Postgres.", transcript: "Let's use Postgres, no, I mean MySQL.") == nil)
        #expect(Output.tidy("The meeting is Tuesday.", transcript: "The meeting is Tuesday, no, it's Wednesday.") == nil)
        #expect(Output.tidy("Use the blue one.", transcript: "Use the blue one, no, that's wrong, the red one.") == nil)
    }

    @Test func doAndHaveQuestionsWithQuantifiersAndNames() {
        #expect(Output.tidy("Do any of you know if it's ready?", transcript: "Do any of you know if it's ready.") != nil)
        #expect(Output.tidy("Do all the tests pass?", transcript: "Do all the tests pass.") != nil)
        #expect(Output.tidy("Do both builds fail?", transcript: "Do both builds fail.") != nil)
        #expect(Output.tidy("Do Tom and Sarah know about the change?", transcript: "Do Tom and Sarah know about the change.") != nil)
        #expect(Output.tidy("Have any of the builds failed?", transcript: "Have any of the builds failed.") != nil)
        #expect(Output.tidy("Have Tom and Sarah seen it?", transcript: "Have Tom and Sarah seen it.") != nil)
        #expect(Output.tidy("Do the new tests pass?", transcript: "Do the new tests pass.") != nil)
        #expect(Output.tidy("Do these look right?", transcript: "Do these look right.") != nil)
        // Instructions with a noun phrase stay instructions.
        #expect(Output.tidy("Do the new tests?", transcript: "Do the new tests.") == nil)
        #expect(Output.tidy("Do the failing tests first?", transcript: "Do the failing tests first.") == nil)
        #expect(Output.tidy("Do your best work?", transcript: "Do your best work.") == nil)
        #expect(Output.tidy("Do all the tests first?", transcript: "Do all the tests first.") == nil)
        #expect(Output.tidy("Do some testing?", transcript: "Do some testing.") == nil)
        #expect(Output.tidy("Have Tom review it?", transcript: "Have Tom review it.") == nil)
    }

    @Test func pseudoCleftsStayStatements() {
        #expect(Output.tidy("What worries me is the latency?", transcript: "What worries me is the latency.") == nil)
        #expect(Output.tidy("What matters most is the speed?", transcript: "What matters most is the speed.") == nil)
        #expect(Output.tidy("What bothers me is that the tests are slow?",
                            transcript: "What bothers me is that the tests are slow.") == nil)
        #expect(Output.tidy("What happened is the build failed?", transcript: "What happened is the build failed.") == nil)
        // Questions that open the same way.
        #expect(Output.tidy("What time is it?", transcript: "What time is it.") != nil)
        #expect(Output.tidy("Which tests are failing?", transcript: "Which tests are failing.") != nil)
        #expect(Output.tidy("Which class is broken?", transcript: "Which class is broken.") != nil)
    }

    @Test func notJustBeforeAFillerIsMeant() {
        #expect(Output.tidy("It's just a bug, it's a design problem.",
                            transcript: "It's not just, like, a bug, it's a design problem.") == nil)
        #expect(Output.tidy("We should only fix it.", transcript: "We should not only, you know, fix it.") == nil)
        #expect(Output.tidy("It's not just a bug, it's a design problem.",
                            transcript: "It's not just, like, a bug, it's a design problem.") != nil)
        #expect(Output.abandonedNegations("It's not just, like, a bug.") == 0)
        #expect(Output.abandonedNegations("It shows all the clients, not the, just the mo, like not the active ones.") == 1)
    }

    @Test func neverMindTakesBackWhatCameBefore() {
        #expect(Output.tidy("Don't send it.", transcript: "Never mind, don't send it.") != nil)
        #expect(Output.tidy("Send it.", transcript: "Never mind, don't send it.") == nil)
        #expect(Output.tidy("Mind the cost, ship it.", transcript: "Never mind the cost, ship it.") == nil)
    }

    @Test func neverMindBeforeANounCorrectsNothing() {
        // "Never mind the cost" takes nothing back, so the number and word checks stay on.
        #expect(Output.tidy("We need 6 servers, never mind the cost.", transcript: "We need 5 servers, never mind the cost.") == nil)
        #expect(Output.tidy("We need servers for the launch, never mind the cost.",
                            transcript: "We need servers for the launch, the staging cluster and the backups, never mind the cost.") == nil)
        #expect(Output.tidy("We need 5 servers, never mind the cost.", transcript: "We need 5 servers, never mind the cost.") != nil)
        #expect(!Output.saysCorrection("We need 5 servers, never mind the cost."))
        #expect(Output.saysCorrection("Never mind, don't send it."))
        #expect(Output.saysCorrection("Send it. Nevermind."))
        // Whole words only.
        #expect(!Output.saysCorrection("I sold the piano, then the car."))
        #expect(Output.saysCorrection("No, I don't think so."))
        #expect(Output.saysCorrection("Send it to Tom, I meant Sarah."))
    }

    @Test func doQuestionCutOffAfterItsDeterminerDoesNotCrash() {
        // A clause that stops after "all the" has no subject: it used to read past the end.
        #expect(Output.tidy("Can you do all the checks before Friday?",
                            transcript: "I want you to, do all the, you know, checks before Friday") == nil)
        #expect(!Output.questionsAlign("Have any of the builds failed? Do both your reports pass?",
                                       with: "I wonder, have any of the, um. Do both your, uh."))
        #expect(Output.questionsAlign("Do both your reports pass?", with: "So, do both your, uh, reports pass."))
    }

    @Test func barePausedWordsAreNotCorrections() {
        // "No" or "wait" without a pause after it corrects nothing.
        #expect(Output.tidy("Yes, no worries, I'll do it.", transcript: "Yes, no problem, I'll do it.") != nil)
        #expect(Output.keepsReplacements("Yes, everything's fine on my side.", transcript: "Yes, no issues on my side."))
        #expect(Output.keepsReplacements("Deploy it once the pipeline is green.",
                                         transcript: "Deploy it, wait for the pipeline to go green."))
        // After only "I mean" or "sorry", a clause with its own subject may be reworded.
        #expect(Output.tidy("It's good; it functions well.", transcript: "It's good, I mean, it works well.") != nil)
        #expect(Output.keepsReplacements("I'll be late, the bus broke down.", transcript: "I'll be late, sorry, I missed the train."))
        // Still corrections: "no" before a pause, and a value after "sorry" or "I mean".
        #expect(Output.tidy("Turn the alerts on.", transcript: "Turn the alerts on, no, off.") == nil)
        #expect(Output.tidy("Turn the alerts on.", transcript: "Turn the alerts on, no wait, off.") == nil)
        #expect(Output.tidy("Set the limit to 50.", transcript: "Set the limit to 50, sorry, 60.") == nil)
        #expect(Output.tidy("Let's use Postgres.", transcript: "Let's use Postgres, I mean MySQL.") == nil)
        #expect(Output.tidy("The meeting is Tuesday.", transcript: "The meeting is Tuesday, no, it's Wednesday.") == nil)
    }

    @Test func decimalReplacementsAreValues() {
        let said = "The budget is one million, no, one point five million."
        #expect(Output.tidy("The budget is 1.5 million.", transcript: said) != nil)
        #expect(Output.tidy("The budget is $1.5M.", transcript: said) != nil)
        #expect(Output.tidy("The budget is $1,500,000.", transcript: said) != nil)
        #expect(Output.tidy("The budget is 1 million.", transcript: said) == nil)
        #expect(Output.tidy("The budget is 1.5.", transcript: said) == nil)
        #expect(Output.tidy("Set it to 2.75.", transcript: "Set it to two point five, no, two point seven five.") != nil)
        #expect(Output.tidy("Set it to 2.5.", transcript: "Set it to two point five, no, two point seven five.") == nil)
        #expect(Output.spokenNumber(["one", "point", "five", "million"])?.value == 1_500_000)
        #expect(Output.spokenNumber(["one", "point", "five", "million"])?.decimal == "15")
        #expect(Output.spokenNumber(["two", "point", "seven", "five"])?.value == 2.75)
        // "One point" is a point, not a decimal.
        #expect(Output.spokenNumber(["one", "point"])?.value == 1)
        // A run no one says stops rather than overflowing.
        #expect(Output.spokenNumber(ArraySlice(Array(repeating: "hundred", count: 20) + ["billion"])) != nil)
        #expect(Output.tidy("Order 5.", transcript: "Order 4, no, nine hundred hundred hundred hundred hundred hundred hundred hundred billion point nine nine billion.") == nil)
    }

    @Test func shortDottedAbbreviationsDontEndSentences() {
        #expect(Output.sentenceCase("her M.Sc. thesis is long") == "Her M.Sc. thesis is long")
        #expect(Output.sentenceCase("she has a B.Sc. from Leeds") == "She has a B.Sc. from Leeds")
        #expect(Output.sentenceCase("fix it in io.js. then retry") == "Fix it in io.js. Then retry")
    }
}

@Suite struct RepairTests {
    /// The transcript as the rewrite sees it, after the mechanical clean-up.
    func cleaned(_ heard: String) -> String { Output.basic(Output.spokenPunctuation(heard)) }

    func repaired(_ reply: String, said: String) -> String? {
        Output.repair(Output.review(reply, transcript: said), transcript: said)
    }

    @Test func reportsWhyItRejected() {
        #expect(Output.review("Fix the login bug.", transcript: "can you fix the login bug").rejections.isEmpty)
        #expect(Output.review("Don't include the appendix.", transcript: "Don't not include the appendix.").rejections
            == [.negativeLost])
        #expect(Output.review("Is the cache stale?", transcript: "The cache is stale.").rejections == [.questionAdded])
        #expect(Output.review("Hi Tom,\n\nOkay, that sounds great.", transcript: "Okay, that sounds great.").rejections
            == [.inventedName])
        #expect(Output.review("", transcript: "hello there").rejections == [.empty])
        let dropped = Output.review("The meeting is on Monday at 3.",
                                    transcript: "The meeting is on Monday at 3. Can you make it?").rejections
        #expect(dropped.contains(.questionLost) && dropped.allSatisfy(\.isMissingContent))
        #expect(!Output.Rejection.negativeAdded.isMissingContent && !Output.Rejection.wordsInvented.isMissingContent)
    }

    @Test func putsBackTheDroppedClosingQuestion() {
        // From real use: a clean rewrite that dropped only "What do you think?".
        let said = cleaned("One of the things that I'm noticing about my outputs is they are um, pretty damn accurate to what I say, which sometimes is good. Um, But at the same time, Like, I feel like they could be made better, and I'm not entirely sure how to describe that. You know, when I think about like, you know, if I gave you the same input of text and asked you to output something, um, that was like effective and legible and to, you know, possibly suggest further context underneath. I feel like you could do it. Um, but it doesn't seem like the, uh, Apple stuff does that. And I don't know if that's necessarily the the the right approach. Like maybe I just need to keep it exactly as it is. What do you think?")
        let reply = "One of the things I'm noticing about my outputs is they are pretty damn accurate to what I say, which sometimes is good. But at the same time, I feel like they could be made better, and I'm not entirely sure how to describe that. When I think about if I gave you the same input of text and asked you to output something, that was effective and legible and to possibly suggest further context underneath. I feel like you could do it. but it doesn't seem like the Apple stuff does that. And I don't know if that's necessarily the right approach. Maybe I just need to keep it exactly as it is."
        #expect(Output.review(reply, transcript: said).rejections == [.questionLost])
        #expect(repaired(reply, said: said) == reply + " What do you think?")
    }

    @Test func putsBackADroppedSentenceWhereItWasSaid() {
        // From real use: the middle of the reasoning went missing.
        let said = cleaned("So, in the invoices section of, um, of the settings, uh, general, uh, screenshot attached. I put this in as a as kind of a default thing because it's what worked for me. But like, I might invoice hourly and some other coach might default to only invoicing by package. So we need to rethink this particular card.")
        let reply = "In the Invoices section of Settings, general, screenshot attached. I put this in as a default because it's what worked for me. But we need to rethink this particular card."
        #expect(repaired(reply, said: said) == "In the Invoices section of Settings, general, screenshot attached. I put this in as a default because it's what worked for me. But like, I might invoice hourly and some other coach might default to only invoicing by package. But we need to rethink this particular card.")
    }

    @Test func putsBackADroppedSentenceWithItsNegative() {
        let said = cleaned("I don't know if we can do anything about this. But whenever I change pages, there's like a like a little blink where it's just like a real simplified, um, greyish background that shows up. Obviously, these are tables loading and stuff like that. Um, I don't know. I find it distracting, but if there's nothing we can do about it, that's fine.")
        // Kept in order, it goes back between its neighbours.
        let clean = "I don't know if we can do anything about this. Whenever I change pages, there's a little blink where it's just a real simplified, greyish background that shows up. Obviously, these are tables loading and stuff like that. I find it distracting, but if there's nothing we can do about it, that's fine."
        #expect(Output.review(clean, transcript: said).rejections == [.negativeLost])
        #expect(repaired(clean, said: said) == "I don't know if we can do anything about this. Whenever I change pages, there's a little blink where it's just a real simplified, greyish background that shows up. Obviously, these are tables loading and stuff like that. I don't know. I find it distracting, but if there's nothing we can do about it, that's fine.")
        // Moved first, as a request: what was said first goes before what followed it.
        let prompt = "I find it distracting, but if there's nothing we can do about it, that's fine. Whenever I change pages, there's a little blink where a real simplified, greyish background shows up. Obviously, these are tables loading and stuff like that."
        #expect(repaired(prompt, said: said) == "I find it distracting, but if there's nothing we can do about it, that's fine. I don't know if we can do anything about this. Whenever I change pages, there's a little blink where a real simplified, greyish background shows up. Obviously, these are tables loading and stuff like that. I don't know.")
    }

    @Test func putsBackLostNumbers() {
        let said = cleaned("Um, what if I'm looking at, like I've got 3 screens. What if I'm looking at one of the screens with the issue?")
        #expect(repaired("What if I'm looking at one of the screens with the issue?", said: said)
            == "What if I'm looking at, like I've got 3 screens. What if I'm looking at one of the screens with the issue?")
    }

    @Test func putsTrailingSentencesAtTheEnd() {
        let said = "Fix the login bug and update the docs. What do you think?"
        #expect(repaired("Fix the login bug.\n- Update the docs.", said: said)
            == "Fix the login bug.\n- Update the docs.\n\nWhat do you think?")
        #expect(repaired("Fix the login bug and update the docs", said: said)
            == "Fix the login bug and update the docs. What do you think?")
    }

    @Test func neverRepairsAChangedMeaning() {
        // A flipped negative: no sentence is missing, so there is nothing to put back.
        #expect(repaired("Don't include the appendix.", said: "Don't not include the appendix.") == nil)
        // A flip next to a dropped sentence is still a flip.
        #expect(repaired("It works on Safari.", said: "It doesn't work on Safari. Can you check?") == nil)
        #expect(repaired("I like it. The layout is fine.",
                         said: "I don't like it. Can you change the colors? The layout is fine.") == nil)
        // An answer in place of the question.
        #expect(repaired("Here's the plan, we ship on Friday. I think it's a good plan.",
                         said: "Here's the plan, we ship on Friday. What do you think?") == nil)
        // A question turned into a statement is still there, just changed.
        #expect(repaired("We should use Postgres. I'm leaning that way.",
                         said: "Should we use Postgres? I'm leaning that way.") == nil)
        // A name, an example or a translation, even with a sentence dropped as well.
        #expect(repaired("Hi Tom,\n\nThe numbers look good.", said: "The numbers look good. What do you think?") == nil)
        #expect(repaired("J'adore les matins.", said: "Translate this into French. I love mornings.") == nil)
        // A "?" the speaker didn't word, with a sentence dropped.
        #expect(repaired("Is the cache stale?", said: "The cache is stale. Clear it before the release.") == nil)
        // A sentence of the model's own, which a put-back sentence could repeat.
        #expect(repaired("The settings page is slow to open. Find out why.",
                         said: "Can you look at the settings page, it's really slow when I open it. I think it's the images. What do you think?") == nil)
    }

    @Test func putsBackEverySentenceDroppedWithTheQuestion() {
        #expect(repaired("The deploy failed twice today.",
                         said: "The deploy failed twice today. I checked the logs and the disk is full. What do you think?")
            == "The deploy failed twice today. I checked the logs and the disk is full. What do you think?")
        // A start the speaker abandoned stays out.
        #expect(repaired("The API is down again and the login fails.",
                         said: "I was going to say the. The API is down again and the login fails. Can you look?")
            == "The API is down again and the login fails. Can you look?")
    }

    @Test func neverPutsBackWhatWasCorrectedAway() {
        #expect(repaired("We ship Monday.", said: "Can we ship Friday? Actually no, scratch that. We ship Monday.") == nil)
        #expect(repaired("It's definitely the red one.",
                         said: "I think it's the red one, or maybe the blue one. No, it's definitely the red one.") == nil)
        // From real use: "I mean" switches the word check off, so putting back only the
        // dropped "I don't know." would pass with two sentences still missing.
        let said = cleaned("Is having the ICF credential in general settings the right place for it. I feel like, um, this is Yeah, I mean, maybe it is. I don't know. Just curious what you think.")
        #expect(repaired("Is having the ICF credential in general settings the right place for it?", said: said) == nil)
        // Repair stays out of any dictation that corrects itself, even where it could
        // safely have put back what came after the correction: it falls back instead.
        #expect(repaired("The budget is 15,000.", said: "The budget is 50,000. Sorry, I mean 15,000. Can you update the sheet?") == nil)
    }

    @Test func neverPutsBackWhatALaterCorrectionTookBack() {
        // A correction a sentence or more later can take back what was said before it.
        #expect(repaired("Book the venue. The budget is 15,000.",
                         said: "The budget is 50,000. Book the venue. Sorry, I mean the budget is 15,000. Can you confirm?") == nil)
        #expect(repaired("Include the Q3 numbers. Send it to Sarah instead.",
                         said: "Send the report to Tom. Include the Q3 numbers. Actually, scratch that, send it to Sarah instead. What do you think?") == nil)
        #expect(repaired("The team is ready. Ship Monday at 4.",
                         said: "Let's ship Friday at 3. The team is ready. Actually no, scratch that, ship Monday at 4. What do you think?") == nil)
    }

    @Test func everyKeptQuestionStillAsks() {
        // Putting back the closing question mustn't hide another question made a statement.
        #expect(repaired("The cache is stale, so clear it before the release.",
                         said: "Is the cache stale? Clear it before the release. Can you check?") == nil)
        #expect(repaired("We can ship on Friday. The tests pass.",
                         said: "Can we ship on Friday? The tests pass. What do you think?") == nil)
        #expect(!Output.keepsQuestions("The cache is stale, so clear it before the release. Can you check?",
                                       transcript: "Is the cache stale? Clear it before the release. Can you check?"))
        // Kept as a question, or as an indirect one.
        #expect(repaired("Can we ship on Friday? The tests pass.",
                         said: "Can we ship on Friday? The tests pass. Could you check the release notes for typos?")
            == "Can we ship on Friday? The tests pass. Could you check the release notes for typos?")
        #expect(repaired("I'm wondering if we're on track for the demo. The slides are done.",
                         said: "I'm wondering, are we on track for the demo? The slides are done. Can you send me the final agenda?")
            == "I'm wondering if we're on track for the demo. The slides are done. Can you send me the final agenda?")
        // A question said in two parts may come back as a question and a statement.
        #expect(Output.keepsQuestions("Can you check the logs? I think the disk is full.",
                                      transcript: "Can you check the logs, I think the disk is full?"))
    }

    @Test func putsTrailingSentencesBeforeASignOff() {
        #expect(repaired("Hi Tom,\n\nThe build is ready for review.\n\nBest,",
                         said: "Hi Tom, the build is ready for review. What do you think?")
            == "Hi Tom,\n\nThe build is ready for review. What do you think?\n\nBest,")
        #expect(repaired("Hi Sarah,\n\nThe draft is in the shared folder.\n\nThanks,",
                         said: "Hi Sarah, the draft is in the shared folder. Can you take a look today?")
            == "Hi Sarah,\n\nThe draft is in the shared folder. Can you take a look today?\n\nThanks,")
        #expect(repaired("Hi Tom,\n\nJacob here, the build is ready for review.\n\nCheers,\nJacob",
                         said: "Hi Tom, Jacob here, the build is ready for review. What do you think?")
            == "Hi Tom,\n\nJacob here, the build is ready for review. What do you think?\n\nCheers,\nJacob")
    }
}

@Suite struct RepairStaysOutOfCorrections {
    @Test func anyCorrectionLikePhraseBlocksRepair() {
        #expect(Output.mayCorrectItself("The budget is 50,000. Book the venue. Hmm, rather 15,000."))
        #expect(Output.mayCorrectItself("Ship it Friday. Oops, Monday."))
        #expect(Output.mayCorrectItself("Use Postgres. Let me rephrase: use MySQL."))
        #expect(!Output.mayCorrectItself("I feel like you could do it. Maybe I should keep it as it is. What do you think?"))
    }
}
