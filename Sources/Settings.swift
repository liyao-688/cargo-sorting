import SwiftUI
import Combine
import UIKit

/// 同一个颜色给两套值：浅色一套、深色一套，由系统按当前外观自己挑
/// 这样切深色不用重建界面，也就不会卡
func adaptive(_ light: UIColor, _ dark: UIColor) -> Color {
    Color(UIColor { trait in
        trait.userInterfaceStyle == .dark ? dark : light
    })
}

/// 强调色：只换「琥珀」这一支，绿/红这些语义色不动，避免语义混乱
enum Accent: Int, CaseIterable, Identifiable {
    case amber = 0, indigo, jade, rose

    var id: Int { rawValue }

    var name: String {
        switch self {
        case .amber: return "琥珀"
        case .indigo: return "靛蓝"
        case .jade: return "松绿"
        case .rose: return "嫣红"
        }
    }

    var main: Color {
        switch self {
        case .amber:  return Color(red: 0.94, green: 0.47, blue: 0.13)
        case .indigo: return Color(red: 0.29, green: 0.38, blue: 0.88)
        case .jade:   return Color(red: 0.09, green: 0.60, blue: 0.41)
        case .rose:   return Color(red: 0.84, green: 0.28, blue: 0.47)
        }
    }

    var deep: Color {
        switch self {
        case .amber:  return Color(red: 0.84, green: 0.31, blue: 0.06)
        case .indigo: return Color(red: 0.16, green: 0.24, blue: 0.72)
        case .jade:   return Color(red: 0.05, green: 0.45, blue: 0.31)
        case .rose:   return Color(red: 0.68, green: 0.15, blue: 0.34)
        }
    }

    var light: Color {
        switch self {
        case .amber:  return Color(red: 1.00, green: 0.64, blue: 0.27)
        case .indigo: return Color(red: 0.47, green: 0.55, blue: 0.98)
        case .jade:   return Color(red: 0.24, green: 0.75, blue: 0.56)
        case .rose:   return Color(red: 0.96, green: 0.46, blue: 0.62)
        }
    }
}

/// 页面底色：影响每页最底下那层柔和渐变，卡片还是系统的分组白，保证字清楚
enum Backdrop: Int, CaseIterable, Identifiable {
    case standard = 0, ivory, mist, celadon, sand

    var id: Int { rawValue }

    var name: String {
        switch self {
        case .standard: return "默认"
        case .ivory:    return "象牙"
        case .mist:     return "雾白"
        case .celadon:  return "青瓷"
        case .sand:     return "暖砂"
        }
    }

    var top: Color {
        switch self {
        case .standard:
            return adaptive(UIColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1),
                            UIColor(red: 0.06, green: 0.06, blue: 0.07, alpha: 1))
        case .ivory:
            return adaptive(UIColor(red: 0.99, green: 0.97, blue: 0.94, alpha: 1),
                            UIColor(red: 0.09, green: 0.08, blue: 0.06, alpha: 1))
        case .mist:
            return adaptive(UIColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1),
                            UIColor(red: 0.06, green: 0.07, blue: 0.09, alpha: 1))
        case .celadon:
            return adaptive(UIColor(red: 0.94, green: 0.97, blue: 0.95, alpha: 1),
                            UIColor(red: 0.05, green: 0.08, blue: 0.07, alpha: 1))
        case .sand:
            return adaptive(UIColor(red: 0.99, green: 0.95, blue: 0.91, alpha: 1),
                            UIColor(red: 0.10, green: 0.08, blue: 0.06, alpha: 1))
        }
    }

    var bottom: Color {
        switch self {
        case .standard:
            return adaptive(UIColor(red: 0.94, green: 0.94, blue: 0.96, alpha: 1),
                            UIColor(red: 0.03, green: 0.03, blue: 0.04, alpha: 1))
        case .ivory:
            return adaptive(UIColor(red: 0.97, green: 0.94, blue: 0.89, alpha: 1),
                            UIColor(red: 0.06, green: 0.05, blue: 0.04, alpha: 1))
        case .mist:
            return adaptive(UIColor(red: 0.93, green: 0.95, blue: 0.98, alpha: 1),
                            UIColor(red: 0.04, green: 0.05, blue: 0.07, alpha: 1))
        case .celadon:
            return adaptive(UIColor(red: 0.89, green: 0.94, blue: 0.91, alpha: 1),
                            UIColor(red: 0.03, green: 0.06, blue: 0.05, alpha: 1))
        case .sand:
            return adaptive(UIColor(red: 0.97, green: 0.92, blue: 0.86, alpha: 1),
                            UIColor(red: 0.08, green: 0.06, blue: 0.05, alpha: 1))
        }
    }

    /// 设置页选色用的小圆点
    var swatch: Color { top }
}

/// 外观：跟随系统 / 强制浅色 / 强制深色
enum Appearance: Int, CaseIterable, Identifiable {
    case system = 0, light, dark

    var id: Int { rawValue }

    var name: String {
        switch self {
        case .system: return "跟随系统"
        case .light:  return "浅色"
        case .dark:   return "深色"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light:  return .light
        case .dark:   return .dark
        }
    }
}

/// 全局设置：改一项立刻写盘、立刻生效。
/// 所有页面都观察它（只读 revision），所以换底色/强调色当场就能看到效果，不用重启。
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    @Published var backdrop: Int { didSet { save("set.backdrop", backdrop) } }
    @Published var accent: Int { didSet { save("set.accent", accent) } }
    @Published var appearance: Int { didSet { save("set.appearance", appearance) } }
    /// 0 慢 / 1 正常 / 2 快
    @Published var speakRate: Int { didSet { save("set.rate", speakRate) } }
    /// 查询提示音
    @Published var sfx: Bool {
        didSet {
            save("set.sfx", sfx)
            SoundPlayer.enabled = sfx
        }
    }
    /// 打开 App 默认停在哪个页面：0 目录 1 查询 2 统计 3 分析
    @Published var launchTab: Int { didSet { save("set.launch", launchTab) } }
    /// 勾「已到齐」时轻震一下
    @Published var haptics: Bool {
        didSet {
            save("set.haptics", haptics)
            SoundPlayer.haptics = haptics
        }
    }
    /// 播报只讲结论一句：现场忙的时候不想听一长串
    @Published var concise: Bool { didSet { save("set.concise", concise) } }
    /// 菜品页勾完一家，展开的面板自动收起
    @Published var autoCollapse: Bool { didSet { save("set.collapse", autoCollapse) } }
    /// 顶部统计条（数字那几格）显不显示
    @Published var showStats: Bool { didSet { save("set.stats", showStats) } }

    /// 只为了让各页重绘：任何设置一变就 +1
    @Published private(set) var revision: Int = 0

    private func save(_ key: String, _ value: Any) {
        UserDefaults.standard.set(value, forKey: key)
        revision &+= 1
    }

    init() {
        let d = UserDefaults.standard
        backdrop = d.object(forKey: "set.backdrop") as? Int ?? 0
        accent = d.object(forKey: "set.accent") as? Int ?? 0
        appearance = d.object(forKey: "set.appearance") as? Int ?? 0
        speakRate = d.object(forKey: "set.rate") as? Int ?? 1
        sfx = d.object(forKey: "set.sfx") as? Bool ?? true
        launchTab = d.object(forKey: "set.launch") as? Int ?? 0
        haptics = d.object(forKey: "set.haptics") as? Bool ?? true
        concise = d.object(forKey: "set.concise") as? Bool ?? false
        autoCollapse = d.object(forKey: "set.collapse") as? Bool ?? false
        showStats = d.object(forKey: "set.stats") as? Bool ?? true
        // 启动时把设置同步给音效（识别固定走联网，没网自动兜底离线）
        SoundPlayer.enabled = sfx
        SoundPlayer.haptics = haptics
    }

    /// 一键回到出厂状态：外观、底色、强调色、语音、交互全归位，数据一条不动
    func resetAll() {
        backdrop = 0
        accent = 0
        appearance = 0
        speakRate = 1
        sfx = true
        launchTab = 0
        haptics = true
        concise = false
        autoCollapse = false
        showStats = true
    }

    var accentStyle: Accent { Accent(rawValue: accent) ?? .amber }
    var backdropStyle: Backdrop { Backdrop(rawValue: backdrop) ?? .standard }
    var appearanceStyle: Appearance { Appearance(rawValue: appearance) ?? .system }
    var scheme: ColorScheme? { appearanceStyle.scheme }

    /// 播报语速，别调太快，仓库里听不清
    var rate: Float {
        switch speakRate {
        case 0: return 0.40
        case 2: return 0.54
        default: return 0.47
        }
    }

    var rateName: String {
        switch speakRate {
        case 0: return "慢"
        case 2: return "快"
        default: return "正常"
        }
    }
}
