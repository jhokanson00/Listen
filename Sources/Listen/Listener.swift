import AVFoundation
import Speech

/// Records the microphone and transcribes it on this Mac with Apple's SpeechAnalyzer.
/// Audio goes straight from the microphone to the speech engine and is never stored.
final class Listener: @unchecked Sendable {
    enum ListenerError: LocalizedError {
        case microphoneDenied, noLanguage, noAudioFormat

        var errorDescription: String? {
            switch self {
            case .microphoneDenied: "Listen isn't allowed to use the microphone."
            case .noLanguage: "Your language isn't supported by on-device transcription."
            case .noAudioFormat: "The speech engine couldn't accept audio from this microphone."
            }
        }
    }

    /// Live text while you talk (finished words plus the engine's current guess).
    var onPartial: (@MainActor (String) -> Void)?
    /// Microphone level, 0…1, for the meter.
    var onLevel: (@MainActor (Float) -> Void)?

    private let engine = AVAudioEngine()
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<String, Error>?
    private var locale: Locale?
    private var format: AVAudioFormat?

    // MARK: Setup

    static var microphoneAllowed: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    /// Asks once; afterwards the answer comes from System Settings.
    static func requestMicrophone() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    /// Makes sure the speech model for your language is on this Mac, downloading it from
    /// Apple through macOS the first time. Returns a progress object while downloading.
    func prepareModel(progress: @escaping @Sendable (Progress) -> Void) async throws {
        let locale = try await resolvedLocale()
        let transcriber = makeTranscriber(locale: locale)
        if await AssetInventory.status(forModules: [transcriber]) != .installed,
           let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            progress(request.progress)
            try await request.downloadAndInstall()
        }
        format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
    }

    private func resolvedLocale() async throws -> Locale {
        if let locale { return locale }
        var found = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current)
        if found == nil {
            found = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US"))
        }
        guard let found else { throw ListenerError.noLanguage }
        locale = found
        return found
    }

    private func makeTranscriber(locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [],
                          reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    }

    // MARK: Recording

    /// Starts the microphone at once so no words are lost while the engine warms up.
    /// `hints` are extra words to listen for (from the screen), awaited only after the
    /// microphone is already running.
    ///
    /// Stops early with CancellationError if its task is cancelled (Esc), so the next
    /// dictation, which waits for this one to be torn down, can open the microphone sooner.
    /// The caller then calls cancel().
    func start(vocabulary: [String], hints: Task<[String], Never>? = nil) async throws {
        guard Self.microphoneAllowed else { throw ListenerError.microphoneDenied }
        let locale = try await resolvedLocale()
        let transcriber = makeTranscriber(locale: locale)
        if format == nil {
            format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        }
        guard let format else { throw ListenerError.noAudioFormat }
        try Task.checkCancellation()

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        input = continuation
        try startMicrophone(into: continuation, as: format)
        try Task.checkCancellation()

        let report = onPartial
        results = Task {
            var finished = AttributedString()
            for try await result in transcriber.results {
                if result.isFinal { finished += result.text }
                let live = result.isFinal ? finished : finished + result.text
                let text = String(live.characters)
                if let report { await report(text) }
            }
            return String(finished.characters)
        }

        let analyzer = SpeechAnalyzer(
            modules: [transcriber],
            options: .init(priority: .userInitiated, modelRetention: .lingering))
        self.analyzer = analyzer
        var seen = Set<String>()
        let words = (vocabulary + (await hints?.value ?? [])).filter { seen.insert($0.lowercased()).inserted }
        try Task.checkCancellation()
        if !words.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = Array(words.prefix(150))
            try await analyzer.setContext(context)
            try Task.checkCancellation()
        }
        // Loading the model is the slow part when it isn't in memory yet.
        try await analyzer.prepareToAnalyze(in: format)
        try Task.checkCancellation()
        try await analyzer.start(inputSequence: stream)
    }

    /// Stops recording and returns everything that was said.
    func stop() async throws -> String {
        stopMicrophone()
        input?.finish()
        input = nil
        defer { analyzer = nil; results = nil }
        try await analyzer?.finalizeAndFinishThroughEndOfInput()
        return try await results?.value.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    func cancel() async {
        stopMicrophone()
        input?.finish()
        input = nil
        await analyzer?.cancelAndFinishNow()
        results?.cancel()
        analyzer = nil
        results = nil
    }

    private func startMicrophone(into continuation: AsyncStream<AnalyzerInput>.Continuation,
                                 as format: AVAudioFormat) throws {
        let node = engine.inputNode
        let natural = node.outputFormat(forBus: 0)
        guard let converter = AVAudioConverter(from: natural, to: format) else {
            throw ListenerError.noAudioFormat
        }
        let level = onLevel
        // A tap left behind by a failed start would make installTap raise an exception.
        node.removeTap(onBus: 0)
        node.installTap(onBus: 0, bufferSize: 2048, format: natural) { buffer, _ in
            if let level {
                let value = Self.level(of: buffer)
                Task { @MainActor in level(value) }
            }
            guard let converted = Self.convert(buffer, with: converter, to: format) else { return }
            continuation.yield(AnalyzerInput(buffer: converted))
        }
        engine.prepare()
        try engine.start()
    }

    private func stopMicrophone() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
    }

    private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter,
                                to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var supplied = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return buffer
        }
        return error == nil && output.frameLength > 0 ? output : nil
    }

    private static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
        let rms = (sum / Float(buffer.frameLength)).squareRoot()
        // Speech sits around -40…-10 dB; map that onto 0…1.
        let db = 20 * log10(max(rms, 0.000_01))
        return min(max((db + 50) / 40, 0), 1)
    }
}
