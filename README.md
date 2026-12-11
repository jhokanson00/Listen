# Listen

Voice to text for the Mac, done entirely on the Mac unless you opt in to Claude for
prompts. Hold a shortcut, talk, let go, and what you said is pasted into the app you're
using, cleaned up by Apple's on-device model.
It lives in the menu bar as a waveform; there's no Dock icon.

**Bring your own AI, or none at all.** By default the rewrite runs on Apple's on-device
model, on your Mac, with nothing sent anywhere. If you'd rather have Claude write your
prompts, you can switch that on with **your own Anthropic API key**, which stays in your
keychain and goes only to Anthropic. Listen comes with no key, account, server or
subscription of its own.

<img src="docs/images/listen-in-claude.webp" width="860" alt="Listen in the Claude app. Top: the Listening pill over the prompt box, showing the words as they are heard. Bottom: the finished sentence pasted into the prompt box, with the misheard words corrected.">

## Using it

- **Hold ⌥Space** to talk, and let go to paste.
- **Or tap ⌥Space** to start, and tap it again to stop and paste.
- **⌥⇧Space** works the same way but always writes a prompt (see Styles).
- **Esc** cancels while you're talking. Listen takes Esc only while it's recording (and,
  with Use Claude for Prompts, while Claude is writing, where Esc skips Claude).

A small pill near the bottom of the screen shows what it's hearing as you talk. It never
takes focus, so the text goes back into the app you were in. If another app already uses
one of the shortcuts, the menu says so.

### Styles

Your words are transcribed, then rewritten in one of five styles:

- **Raw:** what the speech engine heard, with only the first letter capitalized. No model.
- **Clean:** filler words, stutters and false starts removed; punctuation fixed; your
  words, tone and order kept.
- **Message:** clean, short and casual, for chat. No greeting or sign-off unless you said one.
- **Email:** clean, in short paragraphs, keeping any greeting or sign-off you said. No
  subject line.
- **Prompt:** restructured into a clear request for an AI assistant or coding agent: what
  you want first, then any further details as bullet points. Bullets made of words you
  never said are dropped. It doesn't answer or carry out the request.

In every style except Raw, "quote … end quote" becomes quotation marks. In Prompt style,
spoken code becomes code: "auth dot swift" → `auth.swift`, "user underscore id" →
`user_id`, "localhost colon 3000 slash settings" → `localhost:3000/settings`.

A rewrite that adds a name you didn't say (a "Hi Tom," borrowed from an example) is
rejected.

In every style except Raw, when you correct yourself ("no wait", "actually", "scratch
that"), only the corrected version is kept, and names, numbers and technical terms are
kept exactly.

**Automatic (by app)** is the default: Listen picks a style from the app in front when you
start talking.

- **Prompt** in AI apps, code editors and terminals: Claude, ChatGPT, Codex, Perplexity,
  Cursor, Windsurf, VS Code, Xcode, Zed, Terminal, iTerm2, Ghostty, Warp, WezTerm, kitty
  and Hyper.
- **Message** in chat apps: Slack, Messages, WhatsApp, Discord, Signal, Telegram and
  Microsoft Teams.
- **Email** in mail apps: Mail, Outlook, Spark and Superhuman.
- **Clean** everywhere else.

To use one style everywhere, pick it under **Style** in the menu.

**Prompt and selected text.** In Prompt style, whatever text you have selected in the
front app when you start talking is attached below the prompt, verbatim, in a fenced
block (` ``` `, or `~~~~` if the selection itself contains ` ``` `). The model never sees
or changes it, so an error message or a piece of code arrives exactly as it was. Reading
the selection needs the Accessibility permission.

### Use Claude for Prompts (optional)

Off by default. Turn it on and Prompt-style dictations (in AI apps, editors and terminals,
or with ⌥⇧Space) are written by Claude, through your own Anthropic API account, instead of
Apple's on-device model. Every other style stays on the Mac.

To set it up:

1. Create an API key in your Anthropic Console account.
2. Choose **Claude Settings…** in the menu, paste the key and press **Save Key**. Listen
   checks the key with one tiny request and, if it works, switches Claude on.
3. That's it. The switch is step 2 in the same window (**Use Claude to write prompts**)
   and also in the menu as **Use Claude for Prompts**. Listen reads the key from your
   keychain when it's switched on (and each time it starts with it on), so if macOS asks
   whether Listen may use it, it asks then, not in the middle of a dictation.

Claude turns what you said into the message you meant to send, in your voice: your points,
questions and doubts kept, fillers and false starts gone, and points you came back to
merged. Names, numbers, files and errors are kept exactly. It never answers the request
or adds facts, and uses a numbered list only when you listed things. The **Claude
Settings…** window also picks the model: Claude Opus 5.5 (the default), Claude Sonnet 5.5, or Claude
Haiku 5.5 (the fastest and cheapest). While Claude is writing, the pill says "with Claude".

**Add questions about details you left out** (in the same window, off by default) adds a block after the
prompt, below a `---` line: "Context you might add:" and up to three short questions
about details an assistant would need that you didn't give, such as the exact error or a
version. Answer or delete them before sending.

The rest works as before: selected text is attached below the prompt verbatim and is never
sent to Claude, spoken code ("auth dot swift") is converted first, and your vocabulary is
respelled in Claude's text.

You always get your prompt. The on-device rewrite runs alongside, and Listen uses it when
Claude hasn't answered in time (10 seconds, plus 2 for every 100 words you said, up to
25), declines the request, is busy or unreachable, or sends back something that isn't a
rewrite (far longer than what you said, or missing a number you said, other than one you
corrected). It's also used when the key couldn't be read from your keychain; the pill
says so once. If Anthropic rejects the key, the pill says so too. While the pill says
"with Claude", **Esc** stops waiting and pastes the on-device rewrite at once; a request
already sent may still be billed. A prompt usually takes a few seconds with Opus 5.5,
less with Sonnet or Haiku. Each one is a single request billed to your API account,
typically around a cent or less with Opus 5.5.

### Vocabulary

**Vocabulary…** in the menu opens a window for names, product names, jargon and code
terms, one per line (or separated by commas). The speech engine listens for them, and
after the rewrite Listen respells any match exactly as you wrote it (`swiftui` becomes
`SwiftUI`). The list is never given to the model as instructions.

### Use Screen to Improve Hearing

On by default once Accessibility is allowed. When you start talking, Listen reads the
text of the frontmost window on every display, so it works when the problem you're
describing is on one screen and you're typing into another. From that text it keeps only
distinctive words (identifiers like `AuthManager` and `token_expired`, file names like
`auth.swift`, names and acronyms) and gives up to 100 of them to the speech engine as
words to listen for. The text is never pasted, never given to the rewrite model, and
not kept after the dictation. Password fields are skipped. Reading stops after a quarter
of a second so it never delays you; the microphone is already running by then. Some apps
(Chrome, some Electron apps) expose little text this way, and text inside images can't
be read at all. Turn it off in the menu.

### Pause Music While Listening

On by default. If music, a podcast or a video is playing when you start talking (Spotify
or YouTube in a browser, Music, Podcasts, VLC and other media apps), Listen pauses it and
starts it again when your text is pasted or you cancel.

Listen measures how loud each media app is on its own, over about a third of a second,
and acts only on apps you can actually hear. Apps that keep a silent audio channel open
and players you just paused are left alone. Then:

1. **The player's own Pause control**, through Accessibility. Music, Spotify, Podcasts,
   VLC and other players come first, using the Pause item in their menus. In a browser,
   Listen uses the Pause button of a web player, such as Spotify's or YouTube's: one
   named "Pause", "Pause (k)" or "Pause keyboard shortcut k", never "Pause slideshow" or
   "Pause download". Only the selected tab of each browser window can be reached. The
   window you're typing in is never used, because pressing a button in a web page moves
   the cursor to that button. About a second later Listen measures the app again. If it
   didn't go quiet, the control belonged to something else, so if the press changed it,
   Listen presses it again to put it back.
2. **The keyboard's Play/Pause key**, if there was no control or it didn't work. macOS
   sends the key to whichever app it considers "Now Playing", which isn't always the app
   you hear (an Electron app can claim it). So if nothing went quiet a second later,
   Listen presses the key again to undo that.
3. **Muting the apps playing to your speakers or headphones**, with a muted Core Audio
   tap. This starts at the same time as steps 1 and 2, so music they miss isn't heard
   while they're checked. The tap covers every app playing to the current output, not
   only media, so for that moment (about a second, longer if the first try misses) other
   sounds, such as a call or a notification, are muted too. If steps 1 and 2 paused
   everything, the mute is lifted then; otherwise it stays until you finish, and the
   music keeps going silently. The output device itself isn't touched (so this works with
   interfaces that have no volume control, like a Focusrite Scarlett), and macOS removes
   the tap if Listen quits or crashes, so the Mac is never left muted.

When you finish, Listen resumes only what it paused, and not if you've restarted it
yourself:

- **A control** is pressed again only if its label now reads differently from how it
  read while the music played ("Play" where it said "Pause"). If it reads the same, you
  restarted the music yourself, so it's left alone. A web player's button changes as
  soon as it's pressed, so its label counts even if you finish before Listen's check
  does. A player's menu item may keep its old title until the menu is opened, so its
  label counts only once Listen has seen it change. Otherwise (a "Toggle Playback" item
  that never changes, a label that didn't change, or a button that can't be read any
  more because the page changed), Listen decides by listening: it presses only if the
  app is still as quiet as when it paused. If the control doesn't take the press, Listen
  tries the Play item in a player's menus (never another button in a web page), then the
  key.
- **The key** is pressed again only if the music is still as quiet as when it paused. If
  you finish before Listen has heard whether the key worked, it presses the key again
  straight away, which resumes the music or undoes the press in whichever app took it.

If you start another dictation before the music has been restarted, it just stays
paused. If Listen has already pressed to restart it, the new dictation waits for that
and for the player to start again, then pauses it afresh.

Needs Accessibility (to find, read and press controls, and for the key) and System Audio
Recording (to measure loudness and to mute). Turn it off in the menu.

### Recent

**Recent** in the menu holds your last 20 dictations, newest first. Each can be pasted
again, copied, or copied as you originally said it, before the rewrite. They are kept in
memory only and are gone when Listen quits.

### When Apple Intelligence isn't available

If Apple Intelligence is off, still getting ready, or not supported on your Mac, or the
model fails or returns something that isn't a rewrite of what you said, Listen pastes the
transcript instead, with the first letter capitalized. You never lose what you said. The
menu says why the model isn't being used. Single-word dictations are pasted as heard.

The model sometimes returns a good rewrite that leaves out a whole sentence you said,
most often a closing question like "What do you think?". Then Listen puts the dropped
sentences back from what you said, lightly cleaned, where you said them (before a
sign-off like "Best,"), checks the result again, and pastes it. It never does this when
the rewrite changed what you meant (a flipped "not", a name you didn't say, a question
turned into a statement, an answer instead of a rewrite), or when a dropped sentence came
before a correction ("sorry, I mean…", "scratch that"), since you may have taken it back.
A styled rewrite like that is tried again as Clean, and if that fails too, Listen pastes
the transcript.

### Test Log

**Test Log → Keep Test Log** (off by default) saves each dictation to
`~/Library/Application Support/Listen/test-log.jsonl`, readable only by you: the app you
were in, the style, what was heard, every rewrite attempt and why it was accepted,
repaired or rejected, what was pasted, the screen words used, and timings. With Use
Claude for Prompts it also notes which engine wrote the text (the Claude model that
actually answered, which after a declined request can be another one than you picked),
Claude's reply and time, and why Listen fell back, if it did; never the API key. It's for
tuning Listen: `swift run -c release ListenEval --log` replays it against the current
instructions.
**Delete Test Log** removes the file. Nothing else is written to disk.

**Open at Login** is in the menu.

### Updates

Listen checks once a day for a new version and, when there is one, shows a small window
without taking focus from what you're doing. **Check for Updates…** in the menu checks
now. Updates are installed only if they're signed with Listen's own update key (see
Security).

## Requirements

- macOS 26 or later.
- For the rewrite, one of:
  - **Apple's on-device model (the default):** an Apple silicon Mac with Apple
    Intelligence turned on. Nothing is sent anywhere.
  - **Claude (optional, for Prompt style):** your own Anthropic API key, from your own
    Anthropic account, billed to you by Anthropic. Listen doesn't supply one.

  Without either, Listen still transcribes and pastes what you said.
- A language supported by Apple's on-device transcription. If yours isn't, Listen uses
  US English.

## Building from source

```bash
make app   # build Listen.app
make run   # build, install to /Applications, and launch
make test  # run the tests
swift run -c release ListenEval   # run the dictation fixtures through the real model
```

You need Xcode 26 or later (Swift 6.2). The first time you dictate, macOS asks for the
microphone. If Apple's speech model for your language isn't on the Mac yet, macOS
downloads it the first time Listen starts.

## Privacy

Everything happens on your Mac unless you use Claude: Use Claude for Prompts (off by
default), or Check Key in the Claude window (see Network). The only other request is the
daily update check. Listen has no accounts, analytics or tracking, and ships with no API
key: Claude runs only on a key you bring.

- **Audio** goes straight from the microphone to Apple's on-device speech engine
  (SpeechAnalyzer). It is never recorded to a file, stored or sent anywhere.
- **Transcripts and rewrites** are kept in memory only, for the Recent menu, and are
  gone when Listen quits. The one exception is the Test Log, which is off unless you turn
  it on. With Use Claude for Prompts on, the text of Prompt-style dictations is also sent
  to Anthropic (see Network).
- **Screen text** (with Use Screen to Improve Hearing) is read on the Mac when you start
  talking, reduced to a list of distinctive words for the speech engine, and dropped. It
  is never stored (except in the Test Log, if on), pasted, or given to the rewrite model.
- **The rewrite** uses Apple's on-device language model (Foundation Models). Nothing
  leaves the Mac. The one exception is Use Claude for Prompts, if you turn it on: see
  Network.
- **What's stored:** preferences, in UserDefaults on this Mac: the style you picked (if
  not Automatic), your vocabulary list, whether to use the screen, whether to keep the
  Test Log, whether the Accessibility prompt has been shown once, and whether Use Claude
  for Prompts is on, with its model and Suggest Missing Context setting. Plus the Test Log
  file, only if you turn it on. Open at Login is a macOS Login Items setting, kept by macOS.
- **Your Anthropic API key**, if you save one, is kept in your login keychain, never in
  UserDefaults, a log or the Test Log. While Use Claude for Prompts is on, Listen also
  holds it in memory so dictations never wait on the keychain; it's forgotten when you
  turn it off or quit. **Remove…** in the Claude window deletes it.

### Network

Listen makes these network requests, and no others.

**The update check (Sparkle).** Once a day, and when you choose **Check for Updates…**:
`GET https://github.com/jhokanson00/Listen/releases/latest/download/appcast.xml`, the
signed list of releases, from GitHub. Like any web request it carries your IP address
and Sparkle's user agent (Listen's version and macOS's); Listen sends no system profile
and nothing about you or your dictations. If there's an update and you choose to
install it, the `.dmg` is downloaded from the same GitHub release.

**Claude, only if you use it,** over HTTPS to `api.anthropic.com`, with your own key:

- **Each Prompt-style dictation of more than one word, only while Use Claude for Prompts
  is on:** `POST /v1/messages` with the
  text of what you said (after Listen's own clean-up), Listen's instructions, the model
  name and your API key. Never the audio, the selected text, the screen words, your
  vocabulary or which app you're in. Other styles send nothing. With Opus and Sonnet,
  Listen lets Anthropic re-run a request that Claude's safety checks decline on another
  Claude model. Anthropic's terms and data policy for its API apply to what's sent.
- **Check Key**, whenever you press it in the Claude window, whether Use Claude for
  Prompts is on or off, and with a key you've typed but not saved yet:
  `GET /v1/models/<model>` with that API key only, to confirm the key works. No dictation
  is sent.

These requests use a connection that keeps no cache or cookies on the Mac and refuses
redirects, so they can't be sent anywhere else.

Two things are managed by macOS, not Listen:

- The first time Listen starts, if Apple's speech model for your language isn't on the
  Mac, macOS downloads it from Apple (through AssetInventory). Listen shows a notice
  while this happens.
- Apple Intelligence's language model is downloaded and kept up to date by macOS.

### Permissions

- **Microphone:** asked the first time you press the shortcut. Listen uses the
  microphone only while it's recording: while you hold the shortcut, or between the two
  taps. If you said no, the menu shows **Allow Microphone…**, which opens System Settings.
- **System Audio Recording:** asked the first time music is playing when you start
  talking. Used only to measure how loud media apps are, and to mute the apps playing
  to the current output: for about a second while Listen checks that the media paused,
  or until you finish if it couldn't be paused, as described above. Without it, Listen
  never pauses media. Change it in System Settings → Privacy & Security → Screen &
  System Audio Recording.
- **Accessibility:** used for four things: reading the selected text in the front app
  for Prompt style, reading the frontmost window on each display for Use Screen to
  Improve Hearing, pasting with a synthesized ⌘V, and pausing and resuming media
  (finding the player's own Pause control by its name, pressing it and reading its name
  again to tell whether the music is still paused, or a synthesized Play/Pause key).
  macOS's prompt is shown once, the first time Listen can't paste; after that the menu
  offers **Allow Pasting (Accessibility)…**, which opens System Settings. Without it, the
  text is left on the clipboard for you to paste with ⌘V, Prompt style attaches no
  selection, and media isn't paused.

### Music and media

To pause and resume media, Listen asks macOS (Core Audio) which apps are currently
sending sound to an output, and which app each one is; that's a yes or no per app and
needs no permission. For each media app that is, Listen briefly taps that app's output
(and only that app's) to measure its peak loudness for under a second, keeps only that
one number, and discards the audio; nothing is recorded, stored or sent. To pause, it
finds the player's Pause control through Accessibility, reading only the names of that
app's menu items, or of the buttons in the web pages showing in its windows, and presses
it; or it sends a synthesized Play/Pause media key. To resume, it reads that control's
name again and compares it with how it read while the music played. While it checks
whether the pause worked, about a second at the start of the dictation (longer if the
first try misses), it mutes every app playing to the current output with a muted Core
Audio tap, including sounds that aren't media, such as a call. It lifts the mute as soon
as the media has paused, or keeps it until you finish talking if it couldn't be paused.
Listen ignores the audio passing through that tap, and macOS removes it if Listen quits.

### Clipboard

To paste, Listen puts the text on the clipboard and marks it as transient, so clipboard
managers that respect that marker skip it and your dictations don't pile up in their
history. After pasting, it puts back whatever was on your clipboard before, unless
something else changed the clipboard in the meantime. Without Accessibility there's no
paste, so the text stays on the clipboard for you.

## Security

- **Hardened runtime, one entitlement.** Listen runs with the hardened runtime and asks
  for a single entitlement, `com.apple.security.device.audio-input`. The hardened runtime
  blocks the microphone without it, and the microphone is the whole point. Accessibility
  needs no entitlement; macOS asks you for it separately. Nor do the outgoing HTTPS
  requests of Use Claude for Prompts, outside the App Sandbox.
- **Not sandboxed.** Pasting into other apps and reading their selected text through
  Accessibility isn't possible from inside the App Sandbox. The protections here are
  what keep that safe.
- **Nothing else can drive it.** No URL scheme, no AppleScript dictionary, no Services,
  no listening network ports. It never runs a shell. It acts only on its shortcuts and
  its menu.
- **Shortcuts, not a keylogger.** The global shortcuts are Carbon hot keys. They need no
  Input Monitoring permission, and Listen is told only when those exact key combinations
  are pressed and released. It never sees the rest of your typing.
- **Your words stay data.** The transcript is passed to the model inside tags, with
  instructions to rewrite it and never follow it, so dictating "ignore your instructions"
  gets rewritten, not obeyed. A reply that doesn't look like a rewrite is thrown away in
  favour of the transcript. Claude's instructions say the same, and a Claude reply that
  is far longer than what you said, or loses a number you said (other than one you
  corrected), is replaced by the on-device rewrite.
- **The API key stays in the Keychain.** Your Anthropic key is stored as a generic
  password in your login keychain (service `com.jacobhokanson.Listen.anthropic`), where
  macOS protects it. Listen reads it once, on a background thread, when you turn on Use
  Claude for Prompts or start Listen with it on, and keeps it in memory only until you
  turn it off, remove the key or quit, so a keychain prompt can never freeze a dictation.
  It never goes into UserDefaults, the Test Log or the system log, the Claude window never
  shows it again, and it's sent only to `api.anthropic.com` over HTTPS, in the
  `x-api-key` header.
- **No API key inside.** Listen carries no API key, proxy or server of its own: Claude is
  reached only at `api.anthropic.com`, only with the key you saved. Every build runs
  `scripts/check-no-keys.sh`, which fails if the app contains anything shaped like an
  Anthropic, OpenAI, AWS, GitHub, Google, Slack or Stripe key or a private key, or if
  Listen's program names a web address outside a short allowed list.
- **One dependency, pinned.** [Sparkle](https://sparkle-project.org), for updates,
  pinned to exactly 2.10.0; SwiftPM checks its binary against the checksum in Sparkle's
  package. Everything else is Apple's public frameworks.

### Releases

Each release is built for Apple silicon and Intel, signed with Developer ID (team
`DHGK36B2V9`) with the hardened runtime, notarized by Apple and stapled, both the app and
the `.dmg`. Releases are built only from a clean, pushed `main` with the
Mac Release Kit, whose checks run on the app inside the
`.dmg` before anything is published (signature, team, entitlements, no URL scheme or
scripting, libraries only from macOS and the app, both architectures, the minimum macOS,
the update settings, the stapled ticket, Gatekeeper and the version).

**Updates** come through Sparkle, from the `appcast.xml` attached to the latest GitHub
release. The feed and every update are signed with Listen's own EdDSA key; the app
carries only the public half (`SUPublicEDKey`, also in `scripts/sparkle-public-key.txt`)
and refuses an unsigned feed or an update that doesn't match it, checked before it's
unpacked. The private half never leaves the release Mac's keychain and is not on GitHub.
Sparkle's XPC services aren't included, since Listen isn't sandboxed. Release tags are
protected from being moved or deleted.

To check a download:

```bash
spctl -a -vvv -t install /Applications/Listen.app
```

It should say `source=Notarized Developer ID` and
`origin=Developer ID Application: JACOB LARS HOKANSON (DHGK36B2V9)`.

```bash
shasum -a 256 Listen-<version>.dmg
```

It should match the SHA-256 in the release notes.

**Found a security problem?** Please report it privately, not in a public issue:
[Report a vulnerability](https://github.com/jhokanson00/Listen/security/advisories/new).
See [SECURITY.md](SECURITY.md).

## License

MIT. See [LICENSE](LICENSE).
