import AVFoundation
import Observation

@MainActor
@Observable
final class SpeechReader {
    var isSpeaking = false
    var isPaused = false
    @ObservationIgnored var onFinishChapter: (() -> Void)?

    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private let delegateProxy = SpeechDelegateProxy()
    @ObservationIgnored private var pendingUtterances = 0
    @ObservationIgnored private var stopRequested = false

    init() {
        delegateProxy.owner = self
        synthesizer.delegate = delegateProxy
    }

    func toggle(blocks: [ReaderBlock]) {
        if isSpeaking {
            if isPaused {
                resume()
            } else {
                pause()
            }
        } else {
            speak(blocks: blocks)
        }
    }

    func speak(blocks: [ReaderBlock]) {
        let text = Self.plainText(from: blocks)
        Diagnostics.log("Speech", "speak blocks=\(blocks.count) chars=\(text.count)")
        guard !text.isEmpty else {
            Diagnostics.log("Speech", "speak skipped: empty text")
            return
        }
        stopRequested = true
        synthesizer.stopSpeaking(at: .immediate)
        configureSession()
        stopRequested = false
        pendingUtterances = 0
        let voice = AVSpeechSynthesisVoice(language: "zh-CN") ?? AVSpeechSynthesisVoice(language: "zh-TW")
        let chunks = Self.chunks(from: text)
        for chunk in chunks {
            let utterance = AVSpeechUtterance(string: chunk)
            utterance.voice = voice
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.92
            utterance.pitchMultiplier = 1.0
            utterance.postUtteranceDelay = 0.08
            pendingUtterances += 1
            synthesizer.speak(utterance)
        }
        isSpeaking = true
        isPaused = false
        Diagnostics.log("Speech", "started chunks=\(chunks.count) voice=\(voice?.name ?? "none")")
    }

    func pause() {
        guard isSpeaking, !isPaused else { return }
        if synthesizer.pauseSpeaking(at: .word) {
            isPaused = true
            Diagnostics.log("Speech", "paused")
        }
    }

    func resume() {
        guard isSpeaking, isPaused else { return }
        if synthesizer.continueSpeaking() {
            isPaused = false
            Diagnostics.log("Speech", "resumed")
        }
    }

    func stop() {
        stopRequested = true
        synthesizer.stopSpeaking(at: .immediate)
        pendingUtterances = 0
        isSpeaking = false
        isPaused = false
        Diagnostics.log("Speech", "stopped")
    }

    fileprivate func handleUtteranceFinished() {
        guard !stopRequested, isSpeaking else { return }
        pendingUtterances = max(pendingUtterances - 1, 0)
        guard pendingUtterances == 0 else { return }
        isSpeaking = false
        isPaused = false
        Diagnostics.log("Speech", "chapter finished")
        onFinishChapter?()
    }

    private func configureSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true)
    }

    static func plainText(from blocks: [ReaderBlock]) -> String {
        var paragraphs: [String] = []
        for block in blocks where block.kind == .paragraph {
            let text = block.parts.map { $0.text }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                paragraphs.append(text)
            }
        }
        return paragraphs.joined(separator: "\n")
    }

    private static func chunks(from text: String, maxLength: Int = 400) -> [String] {
        var result: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if current.count >= maxLength {
                result.append(current)
                current = ""
            }
        }
        if !current.isEmpty {
            result.append(current)
        }
        return result
    }
}

private final class SpeechDelegateProxy: NSObject, AVSpeechSynthesizerDelegate {
    weak var owner: SpeechReader?

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.owner?.handleUtteranceFinished()
        }
    }
}
