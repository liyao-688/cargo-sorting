import Foundation
import Speech
import AVFoundation
import Combine

/// 离线语音管理器：
/// - 识别使用 SFSpeechRecognizer 并强制 requiresOnDeviceRecognition = true，全程本机完成，不联网
/// - 载入全部菜品/档口名作为识别词表（去重全量传入），提升专有名词准确率
/// - 微信式按住说话：按下开始聆听，松开立即结束并查询；最长聆听 15 秒兜底
/// - 播报使用 AVSpeechSynthesizer 系统中文语音，同样离线；播报中可随时停止；保留上次播报内容以便重播
final class SpeechManager: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var transcript: String = ""
    @Published var isListening: Bool = false
    @Published var isSpeaking: Bool = false
    @Published var errorMessage: String? = nil
    /// 麦克风音量（0~1），给界面画微信式音量条
    @Published var level: Float = 0
    /// 最近一次播报的文字，供“再听一遍”
    @Published var lastSpokenText: String = ""

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let synthesizer = AVSpeechSynthesizer()
    private var maxTimer: Timer?
    /// 按住说话：松开后即使权限回调才到达，也不再启动聆听
    private var wantsListening = false
    /// 音量刷新节流计数
    private var tapCounter = 0

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    // MARK: - 开始 / 停止聆听

    /// contextual：传入全部菜品+档口名，作为识别词表（内部去重全量传入）
    func startListening(contextual: [String] = []) {
        guard !isListening, request == nil else { return }
        errorMessage = nil
        transcript = ""
        wantsListening = true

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
        guard wantsListening, request == nil else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            // 微信式：voiceChat 模式带回声消除、噪声抑制，短句识别更准
            try session.setCategory(.playAndRecord, mode: .voiceChat,
                                    options: [.defaultToSpeaker, .duckOthers, .allowBluetooth])
            try? session.setPreferredSampleRate(48000)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            errorMessage = "无法启动麦克风：\(error.localizedDescription)"
            return
        }

        let inputNode = audioEngine.inputNode
        // 系统级语音处理（降噪），开启失败也不影响识别
        if #available(iOS 13.0, *) {
            try? inputNode.setVoiceProcessingEnabled(true)
        }

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true   // 强制离线识别
        req.shouldReportPartialResults = true
        req.taskHint = .search
        if #available(iOS 16.0, *) {
            req.addsPunctuation = false          // 不自动加标点，便于按词匹配
        }
        // 词表 + 常用问句提示，明显提升「举3」「冰2」「到齐了吗」这类词的识别率
        let hints = ["到齐了吗", "货都到齐", "谁家的", "哪个档口", "多少斤", "几斤",
                     "斤", "筐", "捆", "包", "合计", "今天", "土豆", "芹菜"]
        let words = Array(Set(contextual + hints)).filter { !$0.isEmpty }
        if !words.isEmpty {
            req.contextualStrings = words
        }
        request = req

        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            req.append(buffer)
            // 音量条：每 3 帧更新一次，主线程刷新界面
            guard let self = self else { return }
            self.tapCounter += 1
            if self.tapCounter % 3 == 0, let ch = buffer.floatChannelData?[0] {
                let n = Int(buffer.frameLength)
                var sum: Float = 0
                var i = 0
                while i < n { sum += ch[i] * ch[i]; i += 4 }
                let rms = sqrt(sum / Float(max(n / 4, 1)))
                let lv = min(1, rms * 9)
                DispatchQueue.main.async { self.level = lv }
            }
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
                }
                if error != nil || (result?.isFinal ?? false) {
                    self.stopListening()
                }
            }
        }
    }

    func stopListening() {
        wantsListening = false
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
        level = 0
        // 正在播报时不要打断音频会话，否则播报会被截断
        if !synthesizer.isSpeaking {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    // MARK: - 语音播报（离线）

    func speak(_ text: String) {
        guard !text.isEmpty else { return }
        synthesizer.stopSpeaking(at: .immediate)
        lastSpokenText = text

        // 用 playback 分类，静音键打开时也能听见播报
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true, options: [])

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

    /// 随时停止播报
    func stopSpeaking() {
        synthesizer.stopSpeaking(at: .immediate)
        isSpeaking = false
    }

    // MARK: - AVSpeechSynthesizerDelegate

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { self.isSpeaking = true }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            self.isSpeaking = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { self.isSpeaking = false }
    }
}
