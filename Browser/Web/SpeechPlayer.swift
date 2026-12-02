import Foundation
import AVFoundation
import MediaPlayer
import NaturalLanguage
import Combine

/// "Listen to Page": reads an article aloud paragraph by paragraph with the system voices.
/// Keeps playing with the screen locked and shows lock-screen / Control Center controls.
@MainActor
final class SpeechPlayer: NSObject, ObservableObject {
    static let shared = SpeechPlayer()
    static let rates: [Double] = [0.75, 1, 1.25, 1.5, 1.75, 2]

    @Published private(set) var isActive = false
    @Published private(set) var isPlaying = false
    @Published private(set) var title = ""
    @Published private(set) var site = ""
    @Published private(set) var index = 0
    @Published private(set) var paragraphs: [String] = []
    @Published private(set) var rate: Double

    private let synth = AVSpeechSynthesizer()
    private var voice: AVSpeechSynthesisVoice?
    private var current: ObjectIdentifier?
    private var commandsInstalled = false
    private var bag = Set<AnyCancellable>()

    private override init() {
        rate = AppSettings.shared.speechRate
        super.init()
        synth.delegate = self
        NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] n in
                guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
                self?.pause()
            }
            .store(in: &bag)
    }

    var rateLabel: String { Self.label(for: rate) }
    static func label(for r: Double) -> String { r == 1 ? "1×" : String(format: "%g×", r) }
    var progress: Double { paragraphs.isEmpty ? 0 : Double(index + 1) / Double(paragraphs.count) }

    // MARK: control
    func start(title: String, site: String, paragraphs: [String], language: String?) {
        let clean = paragraphs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !clean.isEmpty else { return }
        halt()
        self.title = title
        self.site = site
        self.paragraphs = clean
        voice = Self.voice(for: language, sample: clean.prefix(15).joined(separator: " "))
        activateSession()
        installRemoteCommands()
        isActive = true
        speak(from: 0)
    }

    func togglePlay() { isPlaying ? pause() : resume() }

    func pause() {
        guard isActive, isPlaying else { return }
        synth.pauseSpeaking(at: .word)
        isPlaying = false
        updateNowPlaying()
    }

    func resume() {
        guard isActive else { return }
        if synth.isPaused { synth.continueSpeaking(); isPlaying = true; updateNowPlaying() } else { speak(from: index) }
    }

    func next() { if index + 1 < paragraphs.count { speak(from: index + 1) } }
    func previous() { speak(from: max(0, index - 1)) }

    func setRate(_ r: Double) {
        rate = r
        AppSettings.shared.speechRate = r
        if isActive && isPlaying { speak(from: index) }   // restart the paragraph at the new speed
    }

    func stop() {
        halt()
        isActive = false
        paragraphs = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: internals
    private func halt() {
        current = nil
        if synth.isSpeaking || synth.isPaused { synth.stopSpeaking(at: .immediate) }
        isPlaying = false
    }

    private func speak(from i: Int) {
        guard paragraphs.indices.contains(i) else { stop(); return }
        halt()
        index = i
        let u = AVSpeechUtterance(string: paragraphs[i])
        u.voice = voice
        u.rate = Self.utteranceRate(for: rate)
        u.preUtteranceDelay = 0
        u.postUtteranceDelay = 0.18
        current = ObjectIdentifier(u)
        synth.speak(u)
        isPlaying = true
        updateNowPlaying()
    }

    fileprivate func finished(_ id: ObjectIdentifier) {
        guard isActive, id == current else { return }
        if index + 1 < paragraphs.count { speak(from: index + 1) } else { stop() }
    }

    /// AVSpeech rates aren't linear: 0.5 is normal speed, ~0.7 is already about twice as fast.
    static func utteranceRate(for multiplier: Double) -> Float {
        let base = Double(AVSpeechUtteranceDefaultSpeechRate)
        let r = multiplier >= 1 ? base + (multiplier - 1) * 0.2 : base - (1 - multiplier) * 0.4
        return Float(min(Double(AVSpeechUtteranceMaximumSpeechRate), max(Double(AVSpeechUtteranceMinimumSpeechRate), r)))
    }

    /// Best installed voice for the article's language (page `lang`, checked against the text itself).
    static func voice(for language: String?, sample: String) -> AVSpeechSynthesisVoice? {
        var code = (language ?? "").replacingOccurrences(of: "_", with: "-").trimmingCharacters(in: .whitespaces)
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(sample.prefix(3000)))
        if let top = recognizer.languageHypotheses(withMaximum: 1).first, top.value > 0.85 {
            let lang = top.key.rawValue
            if code.isEmpty || !code.lowercased().hasPrefix(lang.lowercased()) { code = lang }
        }
        if code.isEmpty { code = Locale.preferredLanguages.first ?? "en-US" }
        let base = String(code.lowercased().prefix(2))
        let candidates = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.lowercased().hasPrefix(base) && !$0.voiceTraits.contains(.isNoveltyVoice)
        }
        let preferredRegion = Locale.preferredLanguages.first { $0.lowercased().hasPrefix(base) }?.lowercased()
        let best = candidates.max { a, b in score(a, code: code.lowercased(), preferred: preferredRegion) < score(b, code: code.lowercased(), preferred: preferredRegion) }
        return best ?? AVSpeechSynthesisVoice(language: code)
    }

    private static func score(_ v: AVSpeechSynthesisVoice, code: String, preferred: String?) -> Int {
        var s = v.quality.rawValue * 10
        let lang = v.language.lowercased()
        if lang == code { s += 5 }
        if let preferred, lang == preferred { s += 3 }
        return s
    }

    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [])
        try? session.setActive(true)
    }

    private func installRemoteCommands() {
        guard !commandsInstalled else { return }
        commandsInstalled = true
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.resume() }
            return .success
        }
        c.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.pause() }
            return .success
        }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.togglePlay() }
            return .success
        }
        c.nextTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.next() }
            return .success
        }
        c.previousTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.previous() }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard isActive else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: site,
            MPMediaItemPropertyAlbumTitle: "Obert · \(index + 1)/\(paragraphs.count)",
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
    }
}

extension SpeechPlayer: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in SpeechPlayer.shared.finished(id) }
    }
}
