import Foundation
import AudioToolbox
import AVFoundation
import UIKit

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

    /// 勾「已到齐」这类打勾动作的轻震：手上给个反馈，不用盯着屏幕看勾没勾上
    static var haptics: Bool {
        get { UserDefaults.standard.object(forKey: "set.haptics") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "set.haptics") }
    }

    /// 发电机只建一次：每次点都新建会有几毫秒延迟，也会多耗电
    private let tick = UIImpactFeedbackGenerator(style: .light)
    private let bump = UINotificationFeedbackGenerator()

    func prepareHaptics() {
        tick.prepare()
        bump.prepare()
    }

    /// 点一下、勾一下
    func tap() {
        guard SoundPlayer.haptics else { return }
        tick.impactOccurred()
        tick.prepare()
    }

    /// 一次动作完成了（比如整家到齐）
    func success() {
        guard SoundPlayer.haptics else { return }
        bump.notificationOccurred(.success)
        bump.prepare()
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
