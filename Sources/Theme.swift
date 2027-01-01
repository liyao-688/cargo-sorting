import SwiftUI
import UIKit

/// 统一视觉：炭墨 + 强调色，圆角卡片、柔和阴影、圆体数字。
/// 强调色和页面底色可在「设置」里换；炭墨与深色自动互相适配（用动态色，不重建界面）
enum Theme {
    /// 主文字色：浅色下炭墨、深色下近白，跟着系统外观自己变
    static var ink: Color {
        adaptive(UIColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1),
                 UIColor(white: 0.96, alpha: 1))
    }
    /// 强调色（默认琥珀），设置里可换
    static var accent: Color { AppSettings.shared.accentStyle.main }
    /// 旧名字全工程都在用，直接指向强调色，调用点一行都不用改
    static var amber: Color { accent }
    static var amberDeep: Color { AppSettings.shared.accentStyle.deep }

    static let jade = Color(red: 0.09, green: 0.60, blue: 0.41)
    static let ruby = Color(red: 0.85, green: 0.22, blue: 0.20)

    static let radius: CGFloat = 18
    static let pad: CGFloat = 14

    /// 每页最底下那层柔和底色，设置里可换
    static var pageBackground: LinearGradient {
        let b = AppSettings.shared.backdropStyle
        return LinearGradient(colors: [b.top, b.bottom], startPoint: .top, endPoint: .bottom)
    }

    static var amberGradient: LinearGradient {
        let a = AppSettings.shared.accentStyle
        return LinearGradient(colors: [a.light, a.deep],
                              startPoint: .topLeading,
                              endPoint: .bottomTrailing)
    }

    /// 首页主卡：强调色亮 → 深，右下角带一点暖光
    static var heroGradient: LinearGradient {
        let a = AppSettings.shared.accentStyle
        return LinearGradient(colors: [a.light, a.main, a.deep],
                              startPoint: .topLeading,
                              endPoint: .bottomTrailing)
    }

    static var inkGradient: LinearGradient {
        LinearGradient(colors: [Color(red: 0.22, green: 0.22, blue: 0.26),
                                Color(red: 0.09, green: 0.09, blue: 0.12)],
                       startPoint: .topLeading,
                       endPoint: .bottomTrailing)
    }

    /// 数字统一用圆体，扫读更快
    static func num(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

/// 卡片：圆角 + 极淡描边 + 柔和阴影
struct CardStyle: ViewModifier {
    var padding: CGFloat
    var fill: Color

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(fill)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.05), radius: 10, x: 0, y: 4)
    }
}

extension View {
    func card(padding: CGFloat = Theme.pad,
              fill: Color = Color(.secondarySystemGroupedBackground)) -> some View {
        modifier(CardStyle(padding: padding, fill: fill))
    }

    /// 每页统一的渐变底：铺在最底层，卡片浮在上面
    func pageBackdrop() -> some View {
        self.background(
            Theme.pageBackground.ignoresSafeArea()
        )
    }

    /// 小胶囊标签
    func pill(_ color: Color = Theme.amber) -> some View {
        self
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.13))
            .foregroundColor(color)
            .clipShape(Capsule())
    }
}

/// 大数字块：标题 + 数字 + 单位，可带渐变底
struct StatTile: View {
    var title: String
    var value: String
    var unit: String = ""
    var gradient: LinearGradient? = nil
    var tint: Color = Theme.amber

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundColor(gradient == nil ? .secondary : Color.white.opacity(0.85))
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(Theme.num(24)).monospacedDigit()
                    .foregroundColor(gradient == nil ? tint : .white)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(gradient == nil ? .secondary : Color.white.opacity(0.8))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
        .padding(.horizontal, 12)
        .background(
            Group {
                if let g = gradient {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(g)
                } else {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                }
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(gradient == nil ? 0.05 : 0), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(gradient == nil ? 0.03 : 0.10), radius: 8, x: 0, y: 4)
    }
}

/// 列表里带图标的行标题
struct RowLabel: View {
    var title: String
    var symbol: String
    var tint: Color = Theme.amber

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(tint)
                .frame(width: 22, height: 22)
                .background(tint.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title)
        }
    }
}
