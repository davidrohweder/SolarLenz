import AVFoundation
import UIKit

/// Ambience, small interface sounds and touch feedback. Respects the silent switch and mixes with the person's own music.
final class SoundStage {
    static let shared = SoundStage()
    enum Effect: String {
        case select, open, close, place = "ar-place", lensOn = "lens-on", lensOff = "lens-off", listen = "voice-start", understood = "voice-stop", unsure = "voice-unsure"
        case scale = "scale-up", scaleDown = "scale-down", correct, wrong = "try-again", tick = "layer", toggle, fly, arrive, discover, complete, found = "ar-found"
    }

    private var ambience: Loop?
    private var ambienceName: String?
    private var effects: [Effect: AVAudioPlayer] = [:]
    private var isDucked = false
    private let prefs = Preferences.shared
    private let selection = UISelectionFeedbackGenerator()
    private let soft = UIImpactFeedbackGenerator(style: .soft), medium = UIImpactFeedbackGenerator(style: .medium), light = UIImpactFeedbackGenerator(style: .light)
    private let notice = UINotificationFeedbackGenerator()

    /// Normal listening: quiet when the phone is on silent, mixed with other apps.
    func useAmbientSession() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        try? s.setActive(true)
    }

    func play(_ effect: Effect) {
        if prefs.haptics {
            switch effect {
            case .select, .listen: selection.selectionChanged()
            case .open, .understood, .arrive, .found, .discover: soft.impactOccurred()
            case .place: medium.impactOccurred()
            case .scale, .scaleDown, .toggle, .fly, .tick, .lensOn, .lensOff, .close: light.impactOccurred(intensity: 0.6)
            case .correct, .complete: notice.notificationOccurred(.success)
            case .wrong, .unsure: notice.notificationOccurred(.warning)
            }
        }
        guard prefs.effectsVolume > 0 else { return }
        if effects[effect] == nil, let url = MediaStore.shared.sound("ui/\(effect.rawValue)") { effects[effect] = try? AVAudioPlayer(contentsOf: url) }
        guard let p = effects[effect] else { return }
        p.volume = Float(prefs.effectsVolume)
        p.currentTime = 0
        p.play()
    }

    /// Fades to the sound of a place. Names are tried in order, and nil fades to silence.
    func setAmbience(_ names: [String]) {
        guard let (name, url) = names.lazy.compactMap({ n in MediaStore.shared.sound("ambience/\(n)").map { (n, $0) } }).first else { fadeOut(); return }
        guard name != ambienceName else { return }
        fadeOut()
        ambienceName = name
        let asset = MediaStore.shared.asset("sounds/ambience/\(name).m4a")
        guard let p = Loop(url, start: asset?.loopStartFrame ?? 0, count: asset?.loopFrameCount) else { return }
        ambience = p
        if prefs.ambienceVolume > 0 { p.play() }
        p.setVolume(level, fadeDuration: 2.5)
    }

    private func fadeOut() {
        guard let old = ambience else { return }
        old.setVolume(0, fadeDuration: 1.8)
        Task { try? await Task.sleep(for: .seconds(2)); old.stop() }
        ambience = nil
        ambienceName = nil
    }

    /// 12 dB down while someone speaks.
    private var level: Float { Float(prefs.ambienceVolume) * 0.7 * (isDucked ? 0.25 : 1) }
    func duck(_ on: Bool) { isDucked = on; ambience?.setVolume(level, fadeDuration: 0.4) }
    func volumeChanged() {
        ambience?.setVolume(level, fadeDuration: 0.2)
        if prefs.ambienceVolume > 0 { if ambience?.isPlaying == false { ambience?.play() } } else { ambience?.pause() }
    }
    func pauseForListening() { ambience?.pause() }
    func resume() { if prefs.ambienceVolume > 0 { ambience?.play() } }
}

/// Plays the seamless middle of a file round and round. The start and end of a compressed file hold silence, which would click.
final class Loop {
    private let engine = AVAudioEngine(), player = AVAudioPlayerNode()
    private let buffer: AVAudioPCMBuffer
    private var fade: Task<Void, Never>?
    private(set) var isPlaying = false

    init?(_ url: URL, start: Int64, count: UInt32?) {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let frames = count ?? AVAudioFrameCount(file.length - start)
        guard let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else { return nil }
        file.framePosition = start
        guard (try? file.read(into: b, frameCount: frames)) != nil else { return nil }
        buffer = b
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: b.format)
        player.volume = 0
    }
    func play() {
        guard !isPlaying else { return }
        guard (try? engine.start()) != nil else { return }
        player.scheduleBuffer(buffer, at: nil, options: .loops)
        player.play()
        isPlaying = true
    }
    func pause() { player.stop(); engine.pause(); isPlaying = false }
    func stop() { fade?.cancel(); player.stop(); engine.stop(); isPlaying = false }
    func setVolume(_ v: Float, fadeDuration: Double) {
        fade?.cancel()
        let from = player.volume, steps = max(1, Int(fadeDuration * 30))
        fade = Task {
            for i in 1...steps {
                if Task.isCancelled { return }
                player.volume = from + (v - from) * Float(i) / Float(steps)
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }
}
