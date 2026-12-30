import Foundation
import AVFoundation
import MediaPlayer
import Observation

/// 原生后台锁屏听书服务（AVSpeechSynthesizer + AVAudioSession + 锁屏 NowPlaying 控制 + 定时关闭）
@Observable
final class TTSService {
    static let shared = TTSService()

    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private let delegateProxy = SpeechDelegateProxy()
    @ObservationIgnored private var paragraphs: [String] = []
    @ObservationIgnored private var currentParagraphIndex: Int = 0
    @ObservationIgnored private var currentBookTitle: String = ""
    @ObservationIgnored private var currentChapterTitle: String = ""
    @ObservationIgnored private var sleepTimer: Timer?

    var isSpeaking: Bool = false
    var isPaused: Bool = false
    var activeParagraphText: String = ""
    var sleepTimerRemainingSeconds: Int = 0

    @ObservationIgnored var onChapterFinished: (() -> Void)?
    @ObservationIgnored var onPreviousChapterRequested: (() -> Void)?
    @ObservationIgnored var onNextChapterRequested: (() -> Void)?

    private init() {
        delegateProxy.onDidFinish = { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.isSpeaking else { return }
                self.currentParagraphIndex += 1
                self.speakCurrentParagraph()
            }
        }
        synthesizer.delegate = delegateProxy
        setupRemoteCommands()
    }

    var availableChineseVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("zh") }
    }

    var sleepTimerLabel: String? {
        guard sleepTimerRemainingSeconds > 0 else { return nil }
        let mins = sleepTimerRemainingSeconds / 60
        let secs = sleepTimerRemainingSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    func setSleepTimer(minutes: Int) {
        sleepTimer?.invalidate()
        sleepTimer = nil
        if minutes <= 0 {
            sleepTimerRemainingSeconds = 0
            return
        }
        sleepTimerRemainingSeconds = minutes * 60
        sleepTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.sleepTimerRemainingSeconds > 1 {
                self.sleepTimerRemainingSeconds -= 1
            } else {
                self.stop()
            }
        }
    }

    func startSpeaking(text: String, bookTitle: String, chapterTitle: String) {
        synthesizer.stopSpeaking(at: .immediate)
        configureAudioSession()

        self.currentBookTitle = bookTitle
        self.currentChapterTitle = chapterTitle
        self.paragraphs = text
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        self.currentParagraphIndex = 0

        guard !paragraphs.isEmpty else { return }
        isSpeaking = true
        isPaused = false
        updateNowPlaying(isPlaying: true)
        speakCurrentParagraph()
    }

    func togglePauseResume() {
        if isPaused {
            synthesizer.continueSpeaking()
            isPaused = false
            updateNowPlaying(isPlaying: true)
        } else if isSpeaking {
            synthesizer.pauseSpeaking(at: .immediate)
            isPaused = true
            updateNowPlaying(isPlaying: false)
        }
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepTimerRemainingSeconds = 0
        paragraphs = []
        currentParagraphIndex = 0
        isSpeaking = false
        isPaused = false
        activeParagraphText = ""
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func speakCurrentParagraph() {
        guard currentParagraphIndex < paragraphs.count else {
            isSpeaking = false
            isPaused = false
            onChapterFinished?()
            return
        }

        let sentence = paragraphs[currentParagraphIndex]
        activeParagraphText = sentence

        let utterance = AVSpeechUtterance(string: sentence)
        utterance.rate = AppSettings.shared.ttsRate
        utterance.pitchMultiplier = 1.0
        utterance.postUtteranceDelay = 0.15

        let preferredId = AppSettings.shared.ttsVoiceIdentifier
        if !preferredId.isEmpty, let voice = AVSpeechSynthesisVoice(identifier: preferredId) {
            utterance.voice = voice
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        }

        synthesizer.speak(utterance)
    }

    // MARK: - 后台音频与锁屏控制中心

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [.allowBluetooth, .allowAirPlay])
            try session.setActive(true)
        } catch {
            // 忽略不支持音频会话的环境错误
        }
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            if self.isPaused { self.togglePauseResume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            if self.isSpeaking && !self.isPaused { self.togglePauseResume() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.togglePauseResume()
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            self?.onNextChapterRequested?()
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            self?.onPreviousChapterRequested?()
            return .success
        }
    }

    private func updateNowPlaying(isPlaying: Bool) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: currentChapterTitle,
            MPMediaItemPropertyArtist: currentBookTitle,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = Double(currentParagraphIndex)
        info[MPMediaItemPropertyPlaybackDuration] = Double(max(paragraphs.count, 1))
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

private final class SpeechDelegateProxy: NSObject, AVSpeechSynthesizerDelegate {
    var onDidFinish: (() -> Void)?

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        onDidFinish?()
    }
}
