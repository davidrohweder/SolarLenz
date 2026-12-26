import AVFoundation
import UIKit

/// Ambience, small interface sounds and touch feedback. Respects the silent switch and mixes with the person's own music.
final class SoundStage {
    static let shared = SoundStage()
    enum Effect: String { case select, open, close, place, lensOn = "lens-on", lensOff = "lens-off", listen, understood, unsure, scale, correct, wrong, tick }

    private var ambience: AVAudioPlayer?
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
            case .open, .understood: soft.impactOccurred()
            case .place: medium.impactOccurred()
            case .scale, .tick, .lensOn, .lensOff, .close: light.impactOccurred(intensity: 0.6)
            case .correct: notice.notificationOccurred(.success)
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
        guard let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.numberOfLoops = -1
        p.volume = 0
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
