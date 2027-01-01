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
    /// 设置页「试听」用的一份轻量实例：只为了出声，不碰麦克风
    static let preview = SpeechManager()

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
    /// 固定联网，用户不用选；某一次网络识别失败只临时降级 20 秒，之后自动回到联网
    static var useOnline: Bool = true
    /// 联网识别临时失败的时间窗：这之后自动恢复联网，别一次失败就整场都退到离线
    private static var onlineBlockedUntil: Date? = nil
    private var onlineNow: Bool {
        if let until = SpeechManager.onlineBlockedUntil, until > Date() { return false }
        return SpeechManager.useOnline
    }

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
        if !onlineNow && !recognizer.supportsOnDeviceRecognition {
            SpeechManager.onlineBlockedUntil = nil
            errorMessage = "此设备不支持离线识别，已改回联网识别。"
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
        let online = onlineNow
        req.requiresOnDeviceRecognition = !online
        req.shouldReportPartialResults = true
        req.taskHint = .dictation
        if #available(iOS 16.0, *) {
            req.addsPunctuation = false          // 不自动加标点，便于按词匹配
        }
        // 识别提示词：现场常说的整句问法 + 当天在用的菜名档口，最多 100 条
        // （词表越长离线越差，所以限量并让整句问法排在最前面——整句最能把短问句掰正）
        let hints = ["货齐了没有", "货齐了吗", "都到齐了吗", "到齐了没有", "齐了没有", "还差哪个", "谁还没到",
                     "都到了吗", "谁家要的", "哪个档口要的", "哪个档口", "多少斤", "几斤", "合计",
                     "今天", "斤", "筐", "捆", "包", "箱", "袋"]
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

        let hwFormat = inputNode.outputFormat(forBus: 0)
        // 采样率为 0 说明音频通路还没就绪（插拔过蓝牙耳机最容易这样）：这时必须让系统用默认格式，
        // 否则 tap 装不上、一句话都识别不出来，表现就是「按着说了却没反应」
        let safeFormat: AVAudioFormat? = (hwFormat.sampleRate > 0 && hwFormat.channelCount > 0) ? hwFormat : nil
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: safeFormat) { [weak self] buffer, _ in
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
                    // 联网识别失败（没网 / 服务一时不可达）：先退回离线让这句话别白说，
                    // 但只降级 20 秒——以前一失败就整场都离线，后面识别就明显变差
                    if SpeechManager.onlineBlockedUntil == nil && SpeechManager.useOnline {
                        SpeechManager.onlineBlockedUntil = Date().addingTimeInterval(20)
                        self.errorMessage = "网络识别一时不通，先用本机识别，再说一次即可。"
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
        let wait: Double = onlineNow ? 0.3 : 0.5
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
        // 念之前统一过一遍读法：斜杠、冒号、百分号不能让系统念成「杠」「比」
        let say = SpeechManager.spoken(text)
        lastSpokenText = say

        // 用 playback 分类，静音键打开时也能听见播报
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true, options: [])

        let utterance = AVSpeechUtterance(string: say)
        // 优先用本机质量最高的中文音色，能用增强版就听起来自然得多
        utterance.voice = SpeechManager.bestChineseVoice()
        utterance.rate = AppSettings.shared.rate
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0
        synthesizer.speak(utterance)
    }

    /// 播报前的读法归一：所有会被念错的符号在这里收口。
    /// 「5/6」→ 六分之五、「3:1」→ 3比1、「20%」→ 百分之二十
    static func spoken(_ text: String) -> String {
        var s = TextCorrector.fixFractions(text)
        s = s.replacingOccurrences(of: "／", with: "比")
        s = s.replacingOccurrences(of: "/", with: "比")
        s = s.replacingOccurrences(of: "：", with: "，")
        s = s.replacingOccurrences(of: ":", with: "比")
        s = s.replacingOccurrences(of: "%", with: "百分之")
        s = s.replacingOccurrences(of: "℃", with: "摄氏度")
        s = s.replacingOccurrences(of: "~", with: "到")
        s = s.replacingOccurrences(of: "--", with: "")
        s = s.replacingOccurrences(of: "—", with: "，")
        return s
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
