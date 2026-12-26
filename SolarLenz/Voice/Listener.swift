import AVFoundation
import Speech

/// Turns speech into text on the phone. Newer phones use SpeechTranscriber; others use DictationTranscriber.
@MainActor
final class Listener {
    enum Problem: Error { case refused, unavailable, needsDownload, failed(String) }
    struct Heard: Sendable { var text: String; var isFinal: Bool; var others: [String] }

    /// Loudness from 0 to 1, for the ribbon.
    private(set) var level: Float = 0
    /// Loudest background seen, to tell "too quiet" from "too noisy".
    private(set) var averageLevel: Float = 0

    private let engine = AVAudioEngine()
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var isRunning = false
    private var run = 0

    static func permission() async -> Bool {
        // The analyzer works on the phone and needs only the microphone.
        await AVAudioApplication.requestRecordPermission()
    }
    static var isRefused: Bool { AVAudioApplication.shared.recordPermission == .denied }

    /// Gets the language files early, so that the first question is quick.
    static func prepare() async {
        guard AVAudioApplication.shared.recordPermission == .granted, let (modules, _) = await modules() else { return }
        if let request = try? await AssetInventory.assetInstallationRequest(supporting: modules) { try? await request.downloadAndInstall() }
    }

    private typealias Results = AsyncThrowingStream<Heard, Error>

    private static func modules() async -> ([any SpeechModule], () -> Results)? {
        let wanted = Locale.current.language.languageCode?.identifier == "en" ? Locale.current : Locale(identifier: "en_US")
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) {
            let t = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .alternativeTranscriptions, .fastResults], attributeOptions: [])
            return ([t], { stream(t.results) { Heard(text: String($0.text.characters), isFinal: $0.isFinal, others: $0.alternatives.map { String($0.characters) }) } })
        }
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: wanted) else { return nil }
        let t = DictationTranscriber(locale: locale, contentHints: [.shortForm], transcriptionOptions: [], reportingOptions: [.volatileResults, .alternativeTranscriptions], attributeOptions: [])
        return ([t], { stream(t.results) { Heard(text: String($0.text.characters), isFinal: $0.isFinal, others: $0.alternatives.map { String($0.characters) }) } })
    }

    private static func stream<S: AsyncSequence & Sendable>(_ source: S, _ map: @escaping @Sendable (S.Element) -> Heard) -> Results where S.Element: Sendable {
        Results { c in
            let task = Task.detached {
                do { for try await r in source { c.yield(map(r)) }; c.finish() } catch { c.finish(throwing: error) }
            }
            c.onTermination = { _ in task.cancel() }
        }
    }

    /// Starts listening. The stream ends when `finish` or `cancel` is called.
    func start(vocabulary: [String]) async throws -> AsyncThrowingStream<Heard, Error> {
        cancel()
        run += 1
        let mine = run
        guard await Self.permission() else { throw Problem.refused }
        guard let (modules, results) = await Self.modules() else { throw Problem.unavailable }
        if await AssetInventory.status(forModules: modules) != .installed {
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: modules) else { throw Problem.needsDownload }
            do { try await request.downloadAndInstall() } catch { throw Problem.needsDownload }
        }
        guard mine == run else { throw CancellationError() }

        let session = AVAudioSession.sharedInstance()
        SoundStage.shared.pauseForListening()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true, options: .notifyOthersOnDeactivation)

        let analyzer = SpeechAnalyzer(modules: modules)
        self.analyzer = analyzer
        let context = AnalysisContext()
        context.contextualStrings[.general] = Array(vocabulary.prefix(100))
        try? await analyzer.setContext(context)

        let node = engine.inputNode, native = node.outputFormat(forBus: 0)
        guard native.sampleRate > 0, native.channelCount > 0 else { throw Problem.unavailable }
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules, considering: native) ?? native
        guard mine == run else { throw CancellationError() }
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        input = continuation
        let converter = MicConverter(from: native, to: format)
        averageLevel = 0
        node.removeTap(onBus: 0)
        // Runs on the audio thread: it touches only what it captures.
        node.installTap(onBus: 0, bufferSize: 1024, format: native, block: Self.tap(converter, continuation) { [weak self] loud in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.level = self.level * 0.55 + loud * 0.45
                self.averageLevel = self.averageLevel * 0.97 + loud * 0.03
            }
        })
        engine.prepare()
        try engine.start()
        isRunning = true
        let heard = results()
        try await analyzer.start(inputSequence: stream)
        return heard
    }

    private nonisolated static func tap(_ converter: MicConverter, _ out: AsyncStream<AnalyzerInput>.Continuation, loud: @escaping @Sendable (Float) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in
            loud(MicConverter.loudness(buffer))
            if let b = converter.convert(buffer) { out.yield(AnalyzerInput(buffer: b)) }
        }
    }

    /// No more sound; lets the last words settle.
    func finish() async {
        guard isRunning else { return }
        stopMicrophone()
        input?.finish()
        input = nil
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        analyzer = nil
    }

    func cancel() {
        run += 1
        guard isRunning || analyzer != nil else { return }
        stopMicrophone()
        input?.finish()
        input = nil
        if let a = analyzer { Task { await a.cancelAndFinishNow() } }
        analyzer = nil
    }

    private func stopMicrophone() {
        guard isRunning else { return }
        isRunning = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        level = 0
        SoundStage.shared.useAmbientSession()
        SoundStage.shared.resume()
    }
}

/// Converts microphone sound to the format the recogniser wants. Used from the audio thread only.
nonisolated final class MicConverter: @unchecked Sendable {
    private let converter: AVAudioConverter?
    private let format: AVAudioFormat

    init(from: AVAudioFormat, to: AVAudioFormat) {
        format = to
        converter = from == to ? nil : AVAudioConverter(from: from, to: to)
        converter?.primeMethod = .none
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        // The engine reuses its buffers, so always hand on a fresh one.
        guard let converter else { return buffer.copy() as? AVAudioPCMBuffer }
        let frames = AVAudioFrameCount((Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate).rounded(.up)) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        var isUsed = false, error: NSError?
        let status = converter.convert(to: out, error: &error) { _, state in
            if isUsed { state.pointee = .noDataNow; return nil }
            isUsed = true
            state.pointee = .haveData
            return buffer
        }
        return status == .error || out.frameLength == 0 ? nil : out
    }

    static func loudness(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += data[i] * data[i] }
        let decibels = 10 * log10(sum / Float(buffer.frameLength) + 1e-9)
        return min(max((decibels + 55) / 45, 0), 1)
    }
}
