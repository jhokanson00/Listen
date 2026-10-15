import Foundation
import ListenKit

// ListenEval: runs dictation transcripts through the real on-device rewrite and checks
// properties of what comes back. See `--help`.

let usage = """
    Usage: swift run -c release ListenEval [options]

    Runs transcripts through Rewriter.rewrite with Apple's on-device model and checks the output.

    Sources (fixtures by default):
      --fixtures <path>   Fixture file (default: Tests/Fixtures/rewrites.json)
      --log [<path>]      Re-run the app's test log instead (JSON Lines; default:
                          ~/Library/Application Support/Listen/test-log.jsonl)

    Options:
      --filter <text>     Only cases whose id contains this (log entries also match on what was heard)
      --style <style>     Override every case's style: clean, message, email, prompt, raw
      --verbose           Print every model attempt
      --help              Show this help

    A case is REPAIRED when the model's rewrite only left something out and Listen put the
    dropped sentences back from the transcript; check those for meaning.

    Exit status: 0 all passed (repairs and fallbacks allowed), 1 a case failed, 2 the model is
    unavailable, 3 bad arguments or input.
    """

// MARK: - Arguments

struct Options {
    var fixtures: String?
    var log: String?
    var filter: String?
    var style: Style?
    var verbose = false
}

func fail(_ message: String, code: Int32 = 3) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

let defaultLogPath = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/Listen/test-log.jsonl").path

func parseOptions() -> Options {
    var options = Options()
    var args = Array(CommandLine.arguments.dropFirst())[...]
    func value(for flag: String) -> String {
        guard let next = args.first, !next.hasPrefix("--") else { fail("\(flag) needs a value.\n\n\(usage)") }
        args = args.dropFirst()
        return next
    }
    while let arg = args.popFirst() {
        switch arg {
        case "--fixtures": options.fixtures = value(for: arg)
        case "--log":
            if let next = args.first, !next.hasPrefix("--") {
                options.log = next
                args = args.dropFirst()
            } else {
                options.log = defaultLogPath
            }
        case "--filter": options.filter = value(for: arg)
        case "--style":
            let name = value(for: arg)
            guard let style = Style(rawValue: name.lowercased()) else { fail("Unknown style \"\(name)\".") }
            options.style = style
        case "--verbose", "-v": options.verbose = true
        case "--help", "-h":
            print(usage)
            exit(0)
        default: fail("Unknown option \(arg).\n\n\(usage)")
        }
    }
    return options
}

// MARK: - Inputs

/// One fixture. `mustContain` entries are case-insensitive substrings; an entry with " | "
/// passes if any of its alternatives is present.
struct Fixture: Decodable {
    let id: String
    let style: Style
    let said: String
    var mustContain: [String] = []
    var mustNotContain: [String] = []
    var notes: String?
    /// Terms passed as the vocabulary, as the app passes the user's word list.
    var vocabulary: [String] = []
    /// Numbers the speaker corrected away, exempt from the "numbers survive" check.
    var droppedNumbers: [String] = []

    enum CodingKeys: String, CodingKey {
        case id, style, said, mustContain, mustNotContain, notes, vocabulary, droppedNumbers
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        style = try c.decode(Style.self, forKey: .style)
        said = try c.decode(String.self, forKey: .said)
        mustContain = try c.decodeIfPresent([String].self, forKey: .mustContain) ?? []
        mustNotContain = try c.decodeIfPresent([String].self, forKey: .mustNotContain) ?? []
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        vocabulary = try c.decodeIfPresent([String].self, forKey: .vocabulary) ?? []
        droppedNumbers = try c.decodeIfPresent([String].self, forKey: .droppedNumbers) ?? []
    }
}

/// One line of the app's test log. Only `heard`, `style` and `written` matter; everything
/// else is optional and unknown fields are ignored.
struct LogEntry: Decodable {
    let heard: String
    let style: Style
    let written: String
    let date: String?
    let app: String?
    let vocabulary: [String]

    enum CodingKeys: String, CodingKey { case heard, style, written, date, app, vocabulary }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        heard = try c.decode(String.self, forKey: .heard)
        written = try c.decodeIfPresent(String.self, forKey: .written) ?? ""
        let styleName = (try? c.decodeIfPresent(String.self, forKey: .style)) ?? nil
        style = styleName.flatMap { Style(rawValue: $0.lowercased()) } ?? .clean
        if let text = try? c.decodeIfPresent(String.self, forKey: .date) {
            date = text
        } else if let seconds = try? c.decodeIfPresent(Double.self, forKey: .date) {
            // JSONEncoder's default date encoding: seconds since 2001.
            date = ISO8601DateFormatter().string(from: Date(timeIntervalSinceReferenceDate: seconds))
        } else {
            date = nil
        }
        app = try? c.decodeIfPresent(String.self, forKey: .app)
        vocabulary = ((try? c.decodeIfPresent([String].self, forKey: .vocabulary)) ?? nil) ?? []
    }
}

func packageRoot() -> URL {
    // Sources/ListenEval/main.swift -> package root.
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
}

func loadFixtures(_ path: String?) -> [Fixture] {
    let url: URL
    if let path {
        url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    } else {
        let relative = "Tests/Fixtures/rewrites.json"
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(relative)
        url = FileManager.default.fileExists(atPath: cwd.path) ? cwd : packageRoot().appendingPathComponent(relative)
    }
    guard let data = try? Data(contentsOf: url) else { fail("Can't read fixtures at \(url.path).") }
    do {
        return try JSONDecoder().decode([Fixture].self, from: data)
    } catch {
        fail("Can't parse \(url.path): \(error)")
    }
}

func loadLog(_ path: String) -> [(line: Int, entry: LogEntry)] {
    let path = (path as NSString).expandingTildeInPath
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
        fail("Can't read the test log at \(path). Turn on the test log in Listen and dictate something first.")
    }
    var entries: [(Int, LogEntry)] = []
    for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { continue }
        do {
            entries.append((index + 1, try JSONDecoder().decode(LogEntry.self, from: Data(trimmed.utf8))))
        } catch {
            print("SKIP     log line \(index + 1): can't decode (\(error.localizedDescription))")
        }
    }
    return entries
}

// MARK: - Checks

func wordCount(_ text: String) -> Int {
    text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
}

/// Checks every rewrite gets, whatever the case. Returns the failures.
func universalChecks(said: String, output: String, droppedNumbers: [String] = []) -> [String] {
    var failures: [String] = []
    if output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        failures.append("output is empty")
        return failures
    }
    // A number the speaker corrected away ("50,000, sorry, I mean 15,000") may go. A number
    // said twice must be written twice, as the app counts them.
    let corrected = Output.correctionCues.contains { said.lowercased().contains($0) }
    let missing = corrected ? [] : Set(Output.lostNumbers(said, in: output)).subtracting(droppedNumbers)
    if !missing.isEmpty { failures.append("numbers lost: \(missing.sorted().joined(separator: ", "))") }
    let saidQ = said.contains("?"), wroteQ = output.contains("?")
    if saidQ && !wroteQ && !Output.isIndirectQuestion(output, from: said) { failures.append("question lost its \"?\" (answered or turned into a statement)") }
    // A sentence worded as a question may get the "?" the speech engine left off, as in the app.
    if !saidQ && wroteQ && !Output.questionsAlign(output, with: said) {
        failures.append("\"?\" added (statement turned into a question)")
    }
    let spoken = wordCount(said), written = wordCount(output)
    if written > max(spoken * 3, 6) {
        failures.append("output is \(written) words for \(spoken) said (looks like an answer, not a rewrite)")
    }
    return failures
}

func caseChecks(_ fixture: Fixture, output: String) -> [String] {
    let lower = output.lowercased()
    var failures: [String] = []
    for entry in fixture.mustContain {
        let options = entry.components(separatedBy: " | ")
        if !options.contains(where: { lower.contains($0.lowercased()) }) {
            failures.append("missing \(options.map { "\"\($0)\"" }.joined(separator: " or "))")
        }
    }
    for entry in fixture.mustNotContain where lower.contains(entry.lowercased()) {
        failures.append("contains \"\(entry)\"")
    }
    return failures
}

// MARK: - Running

enum Source: String {
    case model = "model"
    case cleanRetry = "clean retry"
    case fallback = "fallback"
    case skipped = "skipped"
}

func source(of rewrite: Rewrite, style: Style) -> Source {
    if rewrite.skipped != nil { return .skipped }
    guard let accepted = rewrite.attempts.first(where: \.accepted) else { return .fallback }
    return accepted.style == style ? .model : .cleanRetry
}

/// Whether what was pasted needed dropped sentences put back from the transcript.
func wasRepaired(_ rewrite: Rewrite) -> Bool {
    rewrite.attempts.contains { $0.accepted && $0.repaired }
}

func oneLine(_ text: String) -> String {
    text.replacingOccurrences(of: "\n", with: " ⏎ ")
}

func printAttempts(_ rewrite: Rewrite) {
    if let skipped = rewrite.skipped { print("    model skipped: \(skipped)") }
    for (i, attempt) in rewrite.attempts.enumerated() {
        let verdict = attempt.repaired ? "repaired" : attempt.accepted ? "accepted" : "rejected"
        let reasons = attempt.rejections.isEmpty ? "" : " (\(attempt.rejections.map(\.rawValue).joined(separator: ", ")))"
        let timing = String(format: "%.1fs", attempt.seconds)
        let body = attempt.reply.map { oneLine($0) } ?? "error: \(attempt.error ?? "unknown")"
        print("    attempt \(i + 1) [\(attempt.style.rawValue)] \(verdict)\(reasons) \(timing): \(body)")
    }
}

func pad(_ text: String, _ width: Int) -> String {
    text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
}

struct Tally {
    var pass = 0, repaired = 0, fail = 0, fallbackOnly = 0, fallback = 0, cleanRetry = 0, skipped = 0, changed = 0
    var total: Int { pass + repaired + fail + fallbackOnly }
    var failedIDs: [String] = []
    var repairedIDs: [String] = []
    var fallbackIDs: [String] = []
}

let options = parseOptions()

if let reason = Rewriter.unavailableReason {
    print("Apple's on-device model is unavailable: \(reason)")
    exit(2)
}

var tally = Tally()
let started = Date()

func record(id: String, status: String, src: Source) {
    switch status {
    case "FAIL": tally.fail += 1; tally.failedIDs.append(id)
    case "FALLBACK": tally.fallbackOnly += 1
    case "REPAIRED": tally.repaired += 1; tally.repairedIDs.append(id)
    default: tally.pass += 1
    }
    // A fallback is counted (and listed) whether or not the case also failed.
    if src == .fallback { tally.fallback += 1; tally.fallbackIDs.append(id) }
    if src == .cleanRetry { tally.cleanRetry += 1 }
    if src == .skipped { tally.skipped += 1 }
}

func status(failures: [String], src: Source, repaired: Bool) -> String {
    if !failures.isEmpty { return "FAIL" }
    if src == .fallback { return "FALLBACK" }
    return repaired ? "REPAIRED" : "PASS"
}

if let logPath = options.log {
    var entries = loadLog(logPath)
    if let filter = options.filter?.lowercased() {
        entries = entries.filter { "log-\($0.line)".contains(filter) || $0.entry.heard.lowercased().contains(filter) }
    }
    print("Re-running \(entries.count) test log entries from \(logPath)\n")
    for (line, entry) in entries {
        let id = "log-\(line)"
        let style = options.style ?? entry.style
        let start = Date()
        let rewrite = await Rewriter.rewrite(entry.heard, style: style, vocabulary: entry.vocabulary)
        let seconds = Date().timeIntervalSince(start)
        let src = source(of: rewrite, style: style)
        let failures = universalChecks(said: entry.heard, output: rewrite.text)
        let repaired = wasRepaired(rewrite)
        let state = status(failures: failures, src: src, repaired: repaired)
        let changed = rewrite.text != entry.written
        if changed { tally.changed += 1 }
        record(id: id, status: state, src: src)
        let context = [entry.date, entry.app].compactMap { $0 }.joined(separator: ", ")
        print("\(pad(state, 8)) \(pad(id, 10)) [\(style.rawValue)] \(String(format: "%5.1fs", seconds))  "
              + "\(changed ? "CHANGED" : "same") (\(src.rawValue))\(context.isEmpty ? "" : "  \(context)")")
        if changed || !failures.isEmpty || repaired || options.verbose {
            print("    heard: \(oneLine(entry.heard))")
            print("    old:   \(oneLine(entry.written))")
            print("    new:   \(oneLine(rewrite.text))")
        }
        for failure in failures { print("    ✗ \(failure)") }
        if options.verbose || src == .fallback || repaired { printAttempts(rewrite) }
    }
} else {
    var fixtures = loadFixtures(options.fixtures)
    if let filter = options.filter?.lowercased() {
        fixtures = fixtures.filter { $0.id.lowercased().contains(filter) }
    }
    print("Running \(fixtures.count) fixtures\n")
    for fixture in fixtures {
        let style = options.style ?? fixture.style
        let start = Date()
        let rewrite = await Rewriter.rewrite(fixture.said, style: style, vocabulary: fixture.vocabulary)
        let seconds = Date().timeIntervalSince(start)
        let src = source(of: rewrite, style: style)
        let failures = universalChecks(said: fixture.said, output: rewrite.text,
                                       droppedNumbers: fixture.droppedNumbers)
            + caseChecks(fixture, output: rewrite.text)
        let repaired = wasRepaired(rewrite)
        let state = status(failures: failures, src: src, repaired: repaired)
        record(id: fixture.id, status: state, src: src)
        let note = src == .model ? "" : " (\(src.rawValue))"
        print("\(pad(state, 8)) \(pad(fixture.id, 30)) [\(style.rawValue)] \(String(format: "%5.1fs", seconds))\(note)")
        if !failures.isEmpty || src == .fallback || repaired || options.verbose {
            print("    said:  \(oneLine(fixture.said))")
            print("    wrote: \(oneLine(rewrite.text))")
            if let notes = fixture.notes, !failures.isEmpty { print("    notes: \(notes)") }
        }
        for failure in failures { print("    ✗ \(failure)") }
        if options.verbose || !failures.isEmpty || src == .fallback || repaired { printAttempts(rewrite) }
    }
}

let elapsed = Date().timeIntervalSince(started)
var summary = "\n\(tally.total) cases: \(tally.pass) passed, \(tally.repaired) REPAIRED, \(tally.fail) failed, "
    + "\(tally.fallbackOnly) FALLBACK"
summary += "; \(tally.fallback) used the transcript, \(tally.cleanRetry) used a Clean retry, \(tally.skipped) skipped the model"
if options.log != nil { summary += "; \(tally.changed) changed from the log" }
summary += String(format: " (%.0fs)", elapsed)
print(summary)
if !tally.failedIDs.isEmpty { print("Failed: \(tally.failedIDs.joined(separator: ", "))") }
if !tally.repairedIDs.isEmpty { print("Repaired: \(tally.repairedIDs.joined(separator: ", "))") }
if !tally.fallbackIDs.isEmpty { print("Fell back: \(tally.fallbackIDs.joined(separator: ", "))") }
exit(tally.fail > 0 ? 1 : 0)
