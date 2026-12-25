import Foundation
import Speech
import AVFoundation
import Combine

/// 离线语音管理器：
/// - 识别使用 SFSpeechRecognizer 并强制 requiresOnDeviceRecognition = true，全程本机完成，不联网
/// - 载入全部菜品/档口名作为识别词表（去重全量传入），提升专有名词准确率
/// - 说完约 1.2 秒静音自动结束并查询，也可再点一下立即结束；最长聆听 15 秒兜底
/// - 播报使用 AVSpeechSynthesizer 系统中文语音，同样离线；保留上次播报内容以便重播
final class SpeechManager: ObservableObject {
    @Published var transcript: String = ""
    @Published var isListening: Bool = false
    @Published var errorMessage: String? = nil
    /// 最近一次播报的文字，供“再听一遍”
    @Published var lastSpokenText: String = ""

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let synthesizer = AVSpeechSynthesizer()
    private var silenceTimer: Timer?
    private var maxTimer: Timer?

    // MARK: - 开始 / 停止聆听

    /// contextual：传入全部菜品+档口名，作为识别词表（内部去重全量传入）
    func startListening(contextual: [String] = []) {
        guard !isListening, request == nil else { return }
        errorMessage = nil
        transcript = ""

        guard let recognizer = recognizer, recognizer.isAvailable else {
            errorMessage = "语音识别暂不可用。请到 设置→通用→键盘 开启“听写”，稍后再试。"
            return
        }
        guard recognizer.supportsOnDeviceRecognition else {
            errorMessage = "此设备暂不支持离线中文语音识别，请改用下方文字查询。"
            return
        }

        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else {
                    self.errorMessage = "未获得语音识别权限。请到 设置→货到分拣 中允许“语音识别”。"
                    return
                }
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    DispatchQueue.main.async {
                        guard granted else {
                            self.errorMessage = "未获得麦克风权限。请到 设置→货到分拣 中允许“麦克风”。"
                            return
                        }
                        self.beginSession(contextual: contextual)
                    }
                }
            }
        }
    }

    private func beginSession(contextual: [String]) {
        guard request == nil else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default,
                                    options: [.defaultToSpeaker, .duckOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            errorMessage = "无法启动麦克风：\(error.localizedDescription)"
            return
        }

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true   // 强制离线识别
        req.shouldReportPartialResults = true
        req.taskHint = .search
        let words = Array(Set(contextual)).filter { !$0.isEmpty }
        if !words.isEmpty {
            req.contextualStrings = words
        }
        request = req

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            req.append(buffer)
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            errorMessage = "音频启动失败，请重试。"
            stopListening()
            return
        }
        isListening = true

        // 最长聆听 15 秒兜底
        maxTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            self?.stopListening()
        }

        task = recognizer?.recognitionTask(with: req) { [weak self] result, error in
            guard let self = self else { return }
            DispatchQueue.main.async {
                if let result = result {
                    self.transcript = result.bestTranscription.formattedString
                    // 听到内容后，1.2 秒没新内容就自动结束并查询
                    self.silenceTimer?.invalidate()
                    self.silenceTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { _ in
                        self.stopListening()
                    }
                }
                if error != nil || (result?.isFinal ?? false) {
                    self.stopListening()
                }
            }
        }
    }

    func stopListening() {
        silenceTimer?.invalidate(); silenceTimer = nil
        maxTimer?.invalidate(); maxTimer = nil
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        isListening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - 语音播报（离线）

    func speak(_ text: String) {
        guard !text.isEmpty else { return }
        synthesizer.stopSpeaking(at: .immediate)
        lastSpokenText = text

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = 0.5
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0
        synthesizer.speak(utterance)
    }

    /// 重播最近一次播报内容
    func replay() {
        guard !lastSpokenText.isEmpty else { return }
        speak(lastSpokenText)
    }
}
