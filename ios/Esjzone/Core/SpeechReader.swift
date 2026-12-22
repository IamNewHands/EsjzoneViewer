import AVFoundation
import MediaPlayer
import Observation

@MainActor
@Observable
final class SpeechReader {
    var isSpeaking = false
    var isPaused = false
    @ObservationIgnored var onFinishChapter: (() -> Void)?
    @ObservationIgnored var onNextChapter: (() -> Void)?
    @ObservationIgnored var onPreviousChapter: (() -> Void)?

    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private let delegateProxy = SpeechDelegateProxy()
    @ObservationIgnored private var pendingUtterances = 0
    @ObservationIgnored private var stopRequested = false
    @ObservationIgnored private var lastBlocks: [ReaderBlock] = []
    @ObservationIgnored private var nowPlayingTitle = ""
    @ObservationIgnored private var nowPlayingArtist = ""
    @ObservationIgnored private var canNextChapter = false
    @ObservationIgnored private var canPreviousChapter = false
    @ObservationIgnored private var remoteActive = false
    @ObservationIgnored private var remoteTargets: [(command: MPRemoteCommand, token: Any)] = []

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
        lastBlocks = blocks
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
        refreshNowPlaying()
        Diagnostics.log("Speech", "started chunks=\(chunks.count) voice=\(voice?.name ?? "none")")
    }

    func pause() {
        guard isSpeaking, !isPaused else { return }
        if synthesizer.pauseSpeaking(at: .word) {
            isPaused = true
            refreshNowPlaying()
            Diagnostics.log("Speech", "paused")
        }
    }

    func resume() {
        guard isSpeaking, isPaused else { return }
        if synthesizer.continueSpeaking() {
            isPaused = false
            refreshNowPlaying()
            Diagnostics.log("Speech", "resumed")
        }
    }

    func stop() {
        stopRequested = true
        synthesizer.stopSpeaking(at: .immediate)
        pendingUtterances = 0
        isSpeaking = false
        isPaused = false
        markNowPlayingPaused()
        Diagnostics.log("Speech", "stopped")
    }

    func ensureSessionActive() {
        guard isSpeaking, !isPaused else { return }
        configureSession()
    }

    func updateRemoteMetadata(title: String, artist: String, canNext: Bool, canPrevious: Bool) {
        nowPlayingTitle = title
        nowPlayingArtist = artist
        canNextChapter = canNext
        canPreviousChapter = canPrevious
        activateRemoteCommands()
        refreshNowPlaying()
    }

    func deactivateRemoteControls() {
        stop()
        for item in remoteTargets {
            item.command.removeTarget(item.token)
        }
        remoteTargets.removeAll()
        remoteActive = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    fileprivate func handleUtteranceFinished() {
        guard !stopRequested, isSpeaking else { return }
        pendingUtterances = max(pendingUtterances - 1, 0)
        guard pendingUtterances == 0 else { return }
        isSpeaking = false
        isPaused = false
        markNowPlayingPaused()
        Diagnostics.log("Speech", "chapter finished")
        onFinishChapter?()
    }

    private func configureSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers, .mixWithOthers])
            try session.setActive(true)
        } catch {
            Diagnostics.log("Speech", "audio session failed: \(error.localizedDescription)")
        }
    }

    private func activateRemoteCommands() {
        guard !remoteActive else { return }
        remoteActive = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = false
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
        center.seekForwardCommand.isEnabled = false
        center.seekBackwardCommand.isEnabled = false

        let playToken = center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.handleRemotePlay() }
            return .success
        }
        remoteTargets.append((command: center.playCommand, token: playToken))

        let pauseToken = center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.handleRemotePause() }
            return .success
        }
        remoteTargets.append((command: center.pauseCommand, token: pauseToken))

        let toggleToken = center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.handleRemoteToggle() }
            return .success
        }
        remoteTargets.append((command: center.togglePlayPauseCommand, token: toggleToken))

        let nextToken = center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.handleRemoteNext() }
            return .success
        }
        remoteTargets.append((command: center.nextTrackCommand, token: nextToken))

        let previousToken = center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.handleRemotePrevious() }
            return .success
        }
        remoteTargets.append((command: center.previousTrackCommand, token: previousToken))
    }

    private func refreshNowPlaying() {
        guard remoteActive else { return }
        let center = MPRemoteCommandCenter.shared()
        center.nextTrackCommand.isEnabled = canNextChapter
        center.previousTrackCommand.isEnabled = canPreviousChapter
        let nowPlayingCenter = MPNowPlayingInfoCenter.default()
        guard isSpeaking || isPaused || nowPlayingCenter.nowPlayingInfo != nil else {
            nowPlayingCenter.nowPlayingInfo = nil
            nowPlayingCenter.playbackState = .stopped
            return
        }
        let playing = isSpeaking && !isPaused
        let info: [String: Any] = [
            MPMediaItemPropertyTitle: nowPlayingTitle,
            MPMediaItemPropertyArtist: nowPlayingArtist,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: NSNumber(value: MPNowPlayingInfoMediaType.audio.rawValue),
            MPNowPlayingInfoPropertyIsLiveStream: true
        ]
        nowPlayingCenter.nowPlayingInfo = info
        nowPlayingCenter.playbackState = playing ? .playing : .paused
    }

    private func markNowPlayingPaused() {
        guard remoteActive else { return }
        let nowPlayingCenter = MPNowPlayingInfoCenter.default()
        if var info = nowPlayingCenter.nowPlayingInfo {
            info[MPNowPlayingInfoPropertyPlaybackRate] = 0.0
            nowPlayingCenter.nowPlayingInfo = info
        }
        nowPlayingCenter.playbackState = .paused
    }

    private func handleRemotePlay() {
        Diagnostics.log("Speech", "remote play")
        if isSpeaking {
            resume()
        } else if !lastBlocks.isEmpty {
            speak(blocks: lastBlocks)
        }
    }

    private func handleRemotePause() {
        Diagnostics.log("Speech", "remote pause")
        pause()
    }

    private func handleRemoteToggle() {
        Diagnostics.log("Speech", "remote toggle")
        if isSpeaking {
            if isPaused {
                resume()
            } else {
                pause()
            }
        } else if !lastBlocks.isEmpty {
            speak(blocks: lastBlocks)
        }
    }

    private func handleRemoteNext() {
        Diagnostics.log("Speech", "remote next chapter")
        onNextChapter?()
    }

    private func handleRemotePrevious() {
        Diagnostics.log("Speech", "remote previous chapter")
        onPreviousChapter?()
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
        guard maxLength > 0, !text.isEmpty else { return [] }
        var result: [String] = []
        var start = text.startIndex
        while start < text.endIndex {
            let end = text.index(start, offsetBy: maxLength, limitedBy: text.endIndex) ?? text.endIndex
            result.append(String(text[start..<end]))
            start = end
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
