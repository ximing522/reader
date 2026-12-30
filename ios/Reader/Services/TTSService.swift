import Foundation
import AVFoundation
import MediaPlayer
import Observation

/// 原生后台锁屏听书服务（双引擎：系统 AVSpeechSynthesizer 语速/音调 + Legado 兼容自定义 HTTP TTS 接口）
/// 支持后台播放、锁屏 NowPlaying 控制、睡眠定时、失败自动回退系统语音以及听读同步高亮。
@Observable
final class TTSService {
    static let shared = TTSService()

    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private let speechDelegateProxy = SpeechDelegateProxy()
    @ObservationIgnored private let audioDelegateProxy = AudioPlayerDelegateProxy()
    @ObservationIgnored private var audioPlayer: AVAudioPlayer?
    @ObservationIgnored private var customFetchTask: Task<Void, Never>?
    @ObservationIgnored private var prefetchedAudioData: [Int: Data] = [:]

    @ObservationIgnored private var paragraphs: [String] = []
    @ObservationIgnored private var currentParagraphIndex: Int = 0
    @ObservationIgnored private var currentBookTitle: String = ""
    @ObservationIgnored private var currentChapterTitle: String = ""
    @ObservationIgnored private var sleepTimer: Timer?

    var isSpeaking: Bool = false
    var isPaused: Bool = false
    var activeParagraphText: String = ""
    var sleepTimerRemainingSeconds: Int = 0
    var statusNotice: String? = nil

    @ObservationIgnored var onChapterFinished: (() -> Void)?
    @ObservationIgnored var onPreviousChapterRequested: (() -> Void)?
    @ObservationIgnored var onNextChapterRequested: (() -> Void)?

    private init() {
        speechDelegateProxy.onDidFinish = { [weak self] in
            DispatchQueue.main.async {
                self?.advanceToNextParagraph()
            }
        }
        audioDelegateProxy.onDidFinish = { [weak self] in
            DispatchQueue.main.async {
                self?.advanceToNextParagraph()
            }
        }
        synthesizer.delegate = speechDelegateProxy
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

    var activeEngineLabel: String {
        let s = AppSettings.shared
        if s.customTTSEnabled && !s.customTTSUrlTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return s.customTTSName.isEmpty ? "自定义 TTS" : s.customTTSName
        }
        return "系统语音"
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
        stopPlaybackEngines()
        configureAudioSession()

        self.currentBookTitle = bookTitle
        self.currentChapterTitle = chapterTitle
        self.paragraphs = text
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        self.currentParagraphIndex = 0
        self.prefetchedAudioData.removeAll()
        self.statusNotice = nil

        guard !paragraphs.isEmpty else { return }
        isSpeaking = true
        isPaused = false
        updateNowPlaying(isPlaying: true)
        speakCurrentParagraph()
    }

    func togglePauseResume() {
        if isPaused {
            if let player = audioPlayer {
                player.play()
            } else {
                synthesizer.continueSpeaking()
            }
            isPaused = false
            updateNowPlaying(isPlaying: true)
        } else if isSpeaking {
            if let player = audioPlayer, player.isPlaying {
                player.pause()
            } else {
                synthesizer.pauseSpeaking(at: .immediate)
            }
            isPaused = true
            updateNowPlaying(isPlaying: false)
        }
    }

    func stop() {
        stopPlaybackEngines()
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepTimerRemainingSeconds = 0
        paragraphs = []
        currentParagraphIndex = 0
        prefetchedAudioData.removeAll()
        isSpeaking = false
        isPaused = false
        activeParagraphText = ""
        statusNotice = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    /// 供自定义 TTS 配置页「试听测试」使用
    func testCustomTTS(sampleText: String = "这是一段自定义语音朗读测试，欢迎使用原生阅读。") async throws -> Data {
        let data = try await fetchCustomTTSAudio(for: sampleText)
        await MainActor.run {
            self.stopPlaybackEngines()
            self.configureAudioSession()
            do {
                let player = try AVAudioPlayer(data: data)
                player.enableRate = true
                player.rate = max(0.5, min(2.0, AppSettings.shared.ttsRate * 2.0))
                player.prepareToPlay()
                player.play()
                self.audioPlayer = player
            } catch {
                AppLogger.reader.error("试听自定义 TTS 播放失败: \(error.localizedDescription, privacy: .public)")
            }
        }
        return data
    }

    // MARK: - 内部段落调度

    private func stopPlaybackEngines() {
        customFetchTask?.cancel()
        customFetchTask = nil
        synthesizer.stopSpeaking(at: .immediate)
        audioPlayer?.stop()
        audioPlayer = nil
    }

    private func advanceToNextParagraph() {
        guard isSpeaking else { return }
        currentParagraphIndex += 1
        updateNowPlaying(isPlaying: !isPaused)
        speakCurrentParagraph()
    }

    private func speakCurrentParagraph() {
        guard currentParagraphIndex < paragraphs.count else {
            isSpeaking = false
            isPaused = false
            activeParagraphText = ""
            onChapterFinished?()
            return
        }

        let idx = currentParagraphIndex
        let sentence = paragraphs[idx]
        activeParagraphText = sentence
        updateNowPlaying(isPlaying: true)

        let settings = AppSettings.shared
        let useCustom = settings.customTTSEnabled && !settings.customTTSUrlTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if useCustom {
            speakWithCustomHTTP(index: idx, sentence: sentence)
        } else {
            speakWithSystemVoice(sentence: sentence)
        }
    }

    private func speakWithSystemVoice(sentence: String) {
        let utterance = AVSpeechUtterance(string: sentence)
        utterance.rate = AppSettings.shared.ttsRate
        utterance.pitchMultiplier = max(0.6, min(1.5, AppSettings.shared.ttsPitch))
        utterance.postUtteranceDelay = 0.14

        let preferredId = AppSettings.shared.ttsVoiceIdentifier
        if !preferredId.isEmpty, let voice = AVSpeechSynthesisVoice(identifier: preferredId) {
            utterance.voice = voice
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        }

        synthesizer.speak(utterance)
    }

    private func speakWithCustomHTTP(index: Int, sentence: String) {
        customFetchTask?.cancel()
        customFetchTask = Task {
            do {
                let audioData: Data
                if let cached = await MainActor.run(body: { self.prefetchedAudioData.removeValue(forKey: index) }) {
                    audioData = cached
                } else {
                    audioData = try await self.fetchCustomTTSAudio(for: sentence)
                }
                guard !Task.isCancelled else { return }

                // 提前预拉下一句音频实现无缝衔接
                let nextIdx = index + 1
                if nextIdx < self.paragraphs.count {
                    let nextText = self.paragraphs[nextIdx]
                    Task.detached(priority: .utility) { [weak self] in
                        guard let self, let nextData = try? await self.fetchCustomTTSAudio(for: nextText) else { return }
                        await MainActor.run {
                            if self.isSpeaking && self.currentParagraphIndex == index {
                                self.prefetchedAudioData[nextIdx] = nextData
                            }
                        }
                    }
                }

                await MainActor.run {
                    guard self.isSpeaking && self.currentParagraphIndex == index else { return }
                    do {
                        let player = try AVAudioPlayer(data: audioData)
                        player.delegate = self.audioDelegateProxy
                        player.enableRate = true
                        player.rate = max(0.5, min(2.0, AppSettings.shared.ttsRate * 2.0))
                        player.prepareToPlay()
                        self.audioPlayer = player
                        if !self.isPaused {
                            player.play()
                        }
                    } catch {
                        AppLogger.reader.error("自定义 TTS 音频解码失败，自动回退系统语音: \(error.localizedDescription, privacy: .public)")
                        self.statusNotice = "自定义 TTS 播放失败，已回退系统语音"
                        self.speakWithSystemVoice(sentence: sentence)
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                AppLogger.network.error("自定义 HTTP TTS 请求失败，自动回退系统语音: \(error.localizedDescription, privacy: .public)")
                await MainActor.run {
                    guard self.isSpeaking && self.currentParagraphIndex == index else { return }
                    self.statusNotice = "自定义接口异常，已回退系统语音"
                    self.speakWithSystemVoice(sentence: sentence)
                }
            }
        }
    }

    /// 兼容 Legado HttpTTS 模板变量：`{{speakText}}`、`{{java.encodeURI(speakText)}}`、`{{speakSpeed}}`
    func buildCustomTTSRequest(for text: String) throws -> URLRequest {
        let s = AppSettings.shared
        let template = s.customTTSUrlTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !template.isEmpty else {
            throw NSError(domain: "CustomTTS", code: 400, userInfo: [NSLocalizedDescriptionKey: "自定义 TTS 接口地址为空"])
        }

        let speedInt = Int(round(s.ttsRate * 20)) // 约 7~14（对齐 Legado speakSpeed）
        let encodedText = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text

        func applyVars(_ str: String, urlEncodeText: Bool) -> String {
            str
                .replacingOccurrences(of: "{{java.encodeURI(speakText)}}", with: encodedText)
                .replacingOccurrences(of: "{{encodeURI(speakText)}}", with: encodedText)
                .replacingOccurrences(of: "{{speakText}}", with: urlEncodeText ? encodedText : text)
                .replacingOccurrences(of: "{{speakSpeed}}", with: "\(speedInt)")
        }

        let resolvedUrlStr = applyVars(template, urlEncodeText: true)
        guard let url = URL(string: resolvedUrlStr) else {
            throw NSError(domain: "CustomTTS", code: 400, userInfo: [NSLocalizedDescriptionKey: "无效的自定义 TTS URL"])
        }

        var req = URLRequest(url: url)
        req.httpMethod = s.customTTSMethod.uppercased() == "POST" ? "POST" : "GET"
        req.timeoutInterval = 15

        let headersStr = s.customTTSHeaders.trimmingCharacters(in: .whitespacesAndNewlines)
        if !headersStr.isEmpty,
           let hData = headersStr.data(using: .utf8),
           let hDict = try? JSONSerialization.jsonObject(with: hData) as? [String: Any] {
            for (k, v) in hDict where k.lowercased() != "accept-encoding" {
                req.setValue("\(v)", forHTTPHeaderField: k)
            }
        }

        if req.httpMethod == "POST" {
            let bodyTemplate = s.customTTSBodyTemplate
            let bodyResolved = applyVars(bodyTemplate, urlEncodeText: false)
            req.httpBody = bodyResolved.data(using: .utf8)
            if req.value(forHTTPHeaderField: "Content-Type") == nil {
                let trimmed = bodyResolved.trimmingCharacters(in: .whitespacesAndNewlines)
                req.setValue(
                    trimmed.hasPrefix("{") ? "application/json; charset=utf-8" : "text/plain; charset=utf-8",
                    forHTTPHeaderField: "Content-Type"
                )
            }
        }

        return req
    }

    private func fetchCustomTTSAudio(for text: String) async throws -> Data {
        let req = try buildCustomTTSRequest(for: text)
        let (data, resp) = try await NetworkClient.shared.session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code), !data.isEmpty else {
            throw NSError(domain: "CustomTTS", code: code, userInfo: [NSLocalizedDescriptionKey: "自定义 TTS 返回 HTTP \(code)"])
        }
        return data
    }

    // MARK: - 后台音频与锁屏控制中心

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [.allowBluetooth, .allowAirPlay])
            try session.setActive(true)
        } catch {
            AppLogger.reader.error("配置后台音频会话失败: \(error.localizedDescription, privacy: .public)")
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

private final class AudioPlayerDelegateProxy: NSObject, AVAudioPlayerDelegate {
    var onDidFinish: (() -> Void)?

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        onDidFinish?()
    }
}
