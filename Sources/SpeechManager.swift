import Foundation
import Speech
import AVFoundation
import Combine

/// 语音管理器（联网优先，断网自动退回本机离线识别）：
/// - 识别默认走联网（又准又快，专门优化「大土豆/小土豆」这类近似菜名）；没网或服务不可用时自动切离线
/// - 载入全部菜品/档口名作为识别词表（去重全量传入），提升专有名词准确率
/// - 微信式按住说话：按下开始聆听，松开收尾后查询；上滑取消；最长聆听 15 秒兜底
/// - 播报使用 AVSpeechSynthesizer 系统中文语音；播报中可随时停止；保留上次播报内容以便重播
final class SpeechManager: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    /// 识别中的文字：故意不做成 @Published —— 它每来一段都会变，
    /// 一发布就会把整页消息重绘一遍，语音卡顿大半是它造成的；界面只在松手时取一次最终结果
    var transcript: String = ""
    @Published var isListening: Bool = false
    @Published var isSpeaking: Bool = false
    @Published var errorMessage: String? = nil
    /// 麦克风音量（0~1），给界面画微信式音量条
    /// 单独走一个小对象：只在音量条那小块刷新，不牵动整页重绘
    let meter = LevelMeter()
    var level: Float { meter.value }
    /// 最近一次播报的文字，供“再听一遍”
    @Published var lastSpokenText: String = ""
    /// 这一次是「上滑取消」结束的：界面据此丢掉结果，不查询
    @Published var sessionCancelled: Bool = false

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
    /// 是否已经装了麦克风回调（防止重复 removeTap 出错）
    private var tapInstalled = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    // MARK: - 开始 / 停止聆听

    /// contextual：传入全部菜品+档口名，作为识别词表（内部去重、限量传入）
    /// 是否允许联网识别：联网版又准又快，没网时自动退回离线
    /// 固定联网，用户不用选；本次运行中网络识别报错才临时降级，重启后回到联网
    static var useOnline: Bool = true

    func startListening(contextual: [String] = []) {
        // 上一次刚松手、还在收尾：先把它彻底结束，再开新一轮
        if request != nil || isListening { finalizeSession() }
        errorMessage = nil
        transcript = ""
        sessionCancelled = false
        wantsListening = true

        guard let recognizer = recognizer, recognizer.isAvailable else {
            errorMessage = "语音识别暂不可用。请到 设置→通用→键盘 开启“听写”，稍后再试。"
            return
        }
        // 只有「纯离线」模式才要求设备支持离线识别；联网模式不拦
        if !SpeechManager.useOnline && !recognizer.supportsOnDeviceRecognition {
            errorMessage = "此设备不支持离线识别，已改用联网识别。"
            SpeechManager.useOnline = true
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
        // 联网识别更快更准；断网时自动退回本机离线识别
        req.requiresOnDeviceRecognition = !SpeechManager.useOnline
        req.shouldReportPartialResults = true
        req.taskHint = SpeechManager.useOnline ? .dictation : .search
        if #available(iOS 16.0, *) {
            req.addsPunctuation = false          // 不自动加标点，便于按词匹配
        }
        // 识别提示词：问句模板 + 当天在用的菜名档口，最多 100 条
        // （离线识别对超长词表反而更差，所以限量并让高频词排前面）
        let hints = ["到齐了吗", "货都到齐", "谁家要的", "哪个档口要的", "哪个档口",
                     "多少斤", "几斤", "合计", "今天", "斤", "筐", "捆", "包", "箱", "袋"]
        var words: [String] = []
        var seen = Set<String>()
        for w in contextual + hints where !w.isEmpty && !seen.contains(w) {
            seen.insert(w)
            words.append(w)
            if words.count >= 100 { break }
        }
        if !words.isEmpty {
            req.contextualStrings = words
        }
        request = req

        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            req.append(buffer)
            // 音量条：每 5 帧采一次就够顺（约 10 次/秒），主线程只刷音量条那一小块
            guard let self = self else { return }
            self.tapCounter += 1
            if self.tapCounter % 5 == 0, let ch = buffer.floatChannelData?[0] {
                let n = Int(buffer.frameLength)
                var sum: Float = 0
                var i = 0
                while i < n { sum += ch[i] * ch[i]; i += 4 }
                let rms = sqrt(sum / Float(max(n / 4, 1)))
                let lv = min(1, rms * 9)
                DispatchQueue.main.async { self.meter.value = lv }
            }
        }
        tapInstalled = true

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
                if error != nil {
                    // 联网识别失败（没网 / 服务不可达）：自动退回离线，别让用户干等
                    if SpeechManager.useOnline {
                        SpeechManager.useOnline = false
                        self.errorMessage = "网络识别不可用，已自动改用离线识别，再说一次即可。"
                        self.finalizeSession()
                        return
                    }
                    self.finalizeSession()
                    return
                }
                if result?.isFinal ?? false {
                    // 识别器自己收尾了：直接结束，不再等松手
                    self.finalizeSession()
                }
            }
        }
    }

    /// 松手：先结束录音，给识别器一点时间把最后半句吐完，再触发查询
    /// 联网识别收尾很快，0.3 秒足够；以前固定 0.6 秒是纯离线时代留下的
    func stopListening() {
        wantsListening = false
        maxTimer?.invalidate(); maxTimer = nil
        stopAudio()
        if request == nil {
            finalizeSession()
            return
        }
        request?.endAudio()
        let wait: Double = SpeechManager.useOnline ? 0.3 : 0.5
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            self?.finalizeSession()
        }
    }

    private func stopAudio() {        if audioEngine.isRunning { audioEngine.stop() }
        if tapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
    }

    /// 微信式上滑取消：立刻掐断，不等识别结果，也不触发查询
    func cancelListening() {
        wantsListening = false
        sessionCancelled = true
        maxTimer?.invalidate(); maxTimer = nil
        stopAudio()
        task?.cancel()
        task = nil
        request = nil
        transcript = ""
        meter.value = 0
        isListening = false
        if !synthesizer.isSpeaking {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    /// 真正收尾一次识别：置 isListening = false 会触发界面去查询
    private func finalizeSession() {
        stopAudio()
        task?.cancel()
        task = nil
        request = nil
        isListening = false
        meter.value = 0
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
        // 优先用本机质量最高的中文音色，能用增强版就听起来自然得多
        utterance.voice = SpeechManager.bestChineseVoice()
        utterance.rate = AppSettings.shared.rate
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0
        synthesizer.speak(utterance)
    }

    /// 本机能用的最好中文音色：优质(16+) / 增强 / 默认
    private static var cachedVoice: AVSpeechSynthesisVoice? = nil
    private static func bestChineseVoice() -> AVSpeechSynthesisVoice? {
        if let c = cachedVoice { return c }
        let zh = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.hasPrefix("zh")
        }
        var pick: AVSpeechSynthesisVoice?
        // premium 音色只有 iOS 16 以上才有，iOS 15 里写 .premium 会直接编译不过
        if #available(iOS 16.0, *) {
            pick = zh.first { $0.quality == .premium }
        }
        if pick == nil {
            pick = zh.first { $0.quality == .enhanced }
        }
        if pick == nil {
            pick = AVSpeechSynthesisVoice(language: "zh-CN")
        }
        cachedVoice = pick
        return pick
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

/// 只装音量的小对象：音量每 0.1 秒变一次，绝不能带着消息列表一起重绘
final class LevelMeter: ObservableObject {
    @Published var value: Float = 0
}
