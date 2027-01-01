import Foundation
import AudioToolbox
import AVFoundation

/// 语音问询用的三声反馈音（全离线，不加任何音频文件到包里）：
/// - 按住开口：Tock，一声闷「嗒」，像微信按下说话那下
/// - 说完出结果：Tink，清亮一点，告诉你「听到了」
/// - 上滑取消：Pop，短促收尾
/// 优先读系统自带的 UISounds（圆润、不刺耳），读不到就退回系统音效 ID，保证一定有声音。
final class SoundPlayer {
    static let shared = SoundPlayer()

    /// 用户可在「查询」页右上角直接关掉
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "sfxOn") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "sfxOn") }
    }

    private var cache: [String: SystemSoundID] = [:]

    private func id(_ file: String, fallback: SystemSoundID) -> SystemSoundID {
        if let c = cache[file] { return c }
        let path = "/System/Library/Audio/UISounds/" + file
        if FileManager.default.fileExists(atPath: path) {
            var sid: SystemSoundID = 0
            if AudioServicesCreateSystemSoundID(URL(fileURLWithPath: path) as CFURL, &sid) == kAudioServicesNoError {
                cache[file] = sid
                return sid
            }
        }
        cache[file] = fallback
        return fallback
    }

    /// 开始聆听
    func start() {
        guard SoundPlayer.enabled else { return }
        AudioServicesPlaySystemSound(id("Tock.caf", fallback: 1104))
    }

    /// 识别完成、结果出来了
    func done() {
        guard SoundPlayer.enabled else { return }
        AudioServicesPlaySystemSound(id("Tink.caf", fallback: 1105))
    }

    /// 上滑取消
    func cancel() {
        guard SoundPlayer.enabled else { return }
        AudioServicesPlaySystemSound(id("Pop.caf", fallback: 1053))
    }
}
