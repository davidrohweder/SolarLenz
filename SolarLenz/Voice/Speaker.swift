import AVFoundation

/// Reads answers and stories aloud with the best system voice installed.
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = Speaker()
    private let synthesizer = AVSpeechSynthesizer()
    private var finished: CheckedContinuation<Bool, Never>?
    private var current: AVSpeechUtterance?
    private(set) var isSpeaking = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    private lazy var voice: AVSpeechSynthesisVoice? = {
        let code = AVSpeechSynthesisVoice.currentLanguageCode()
        let english = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") && !$0.voiceTraits.contains(.isNoveltyVoice) }
        return english.max { a, b in
            func rank(_ v: AVSpeechSynthesisVoice) -> Int { v.quality.rawValue * 10 + (v.language == code ? 5 : 0) }
            return rank(a) < rank(b)
        } ?? AVSpeechSynthesisVoice(language: "en-US")
    }()

    /// Speaks and returns true when it reached the end, false when it was stopped.
    @discardableResult func say(_ text: String) async -> Bool {
        stop()
        guard !text.isEmpty else { return true }
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs.map(\.portType)
        let onHeadphones = outputs.contains { [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .airPlay, .usbAudio].contains($0) }
        // With headphones on, the silent switch isn't about us.
        try? session.setCategory(onHeadphones ? .playback : .soloAmbient, mode: .spokenAudio, options: [])
        try? session.setActive(true)
        SoundStage.shared.duck(true)
        let u = AVSpeechUtterance(string: text.replacingOccurrences(of: "\u{2212}", with: "minus "))
        u.voice = voice
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 0.98
        u.volume = Float(Preferences.shared.narrationVolume)
        u.preUtteranceDelay = 0
        isSpeaking = true
        current = u
        let ended = await withCheckedContinuation { c in
            finished = c
            synthesizer.speak(u)
        }
        return ended
    }

    func stop() {
        guard isSpeaking else { return }
        synthesizer.stopSpeaking(at: .immediate)
        end(false, current)
    }

    private func end(_ ok: Bool, _ utterance: AVSpeechUtterance?) {
        guard utterance === current, isSpeaking else { return }
        isSpeaking = false
        current = nil
        SoundStage.shared.duck(false)
        SoundStage.shared.useAmbientSession()
        SoundStage.shared.resume()
        finished?.resume(returning: ok)
        finished = nil
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        nonisolated(unsafe) let u = u
        Task { @MainActor in self.end(true, u) }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        nonisolated(unsafe) let u = u
        Task { @MainActor in self.end(false, u) }
    }
}
