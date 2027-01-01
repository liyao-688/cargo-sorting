import SwiftUI
import AVFoundation

/// 系统设置：外观、页面底色、强调色、语音、数据、关于
/// 改哪一项当场就生效（各页都在观察 AppSettings），不用重启
struct SettingsView: View {
    @EnvironmentObject var store: SortingStore
    @ObservedObject private var s = AppSettings.shared

    @State private var clearing: ClearKind? = nil
    @State private var toast: String? = nil

    private var today: String { SortingStore.dayKey(of: Date()) }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 14) {
                    appearanceCard
                    backdropCard
                    accentCard
                    speechCard
                    interactionCard
                    dataCard
                    aboutCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 28)
            }
            .pageBackdrop()
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
        }
        // 固定单栏：iPad 上也不会变成「左边导航、右边内容」那种分栏，
        // 点开设置就是整页，不用再点上面那个按钮把侧栏拨出来
        .navigationViewStyle(.stack)
        .overlay(alignment: .top) {
            if let t = toast {
                Text(t)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Theme.ink.opacity(0.88)))
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .alert(clearTitle, isPresented: Binding(get: { clearing != nil },
                                                set: { if !$0 { clearing = nil } })) {
            Button("取消", role: .cancel) { clearing = nil }
            Button(clearing == .all ? "全部清空" : "清除", role: .destructive) {
                if clearing == .all {
                    store.clearAll()
                    show("已清空全部数据")
                } else {
                    store.clearDay(today)
                    show("已清除今天的数据")
                }
                clearing = nil
            }
        } message: {
            Text(clearMessage)
        }
    }

    private enum ClearKind { case day, all }

    private var clearTitle: String {
        clearing == .all ? "清空全部数据？" : "清除今天的数据？"
    }

    private var clearMessage: String {
        clearing == .all
            ? "所有日期的数量、备注、到货标记和分货记录都会删掉，删了找不回来。"
            : "今天所有数量、备注和「货已到齐」标记都会删掉，其他日期不受影响。"
    }

    // MARK: - 各块

    private var appearanceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            RowLabel(title: "外观", symbol: "circle.lefthalf.filled")
            HStack(spacing: 8) {
                ForEach(Appearance.allCases) { item in
                    segButton(item.name, s.appearance == item.rawValue) {
                        s.appearance = item.rawValue
                    }
                }
            }
        }
        .card()
    }

    private var backdropCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            RowLabel(title: "页面底色", symbol: "paintpalette.fill")
            HStack(spacing: 14) {
                ForEach(Backdrop.allCases) { item in
                    VStack(spacing: 6) {
                        ZStack {
                            Circle()
                                .fill(LinearGradient(colors: [item.top, item.bottom],
                                                     startPoint: .top, endPoint: .bottom))
                                .frame(width: 40, height: 40)
                                .overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 1))
                            if s.backdrop == item.rawValue {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(Theme.accent)
                            }
                        }
                        .overlay(
                            Circle()
                                .stroke(Theme.accent, lineWidth: s.backdrop == item.rawValue ? 2.5 : 0)
                                .frame(width: 46, height: 46)
                        )
                        .frame(width: 46, height: 46)
                        Text(item.name)
                            .font(.system(size: 10, weight: s.backdrop == item.rawValue ? .bold : .regular))
                            .foregroundColor(s.backdrop == item.rawValue ? Theme.ink : .secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.15)) { s.backdrop = item.rawValue }
                    }
                }
            }
            Text("只换每页最底下那层底色，卡片还是系统的分组白，字不会看不清。")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }
        .card()
    }

    private var accentCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            RowLabel(title: "强调色", symbol: "sparkles")
            HStack(spacing: 14) {
                ForEach(Accent.allCases) { item in
                    VStack(spacing: 6) {
                        ZStack {
                            Circle()
                                .fill(LinearGradient(colors: [item.light, item.deep],
                                                     startPoint: .topLeading,
                                                     endPoint: .bottomTrailing))
                                .frame(width: 40, height: 40)
                            if s.accent == item.rawValue {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(.white)
                            }
                        }
                        .overlay(
                            Circle()
                                .stroke(item.deep.opacity(s.accent == item.rawValue ? 1 : 0), lineWidth: 2.5)
                                .frame(width: 46, height: 46)
                        )
                        .frame(width: 46, height: 46)
                        Text(item.name)
                            .font(.system(size: 10, weight: s.accent == item.rawValue ? .bold : .regular))
                            .foregroundColor(s.accent == item.rawValue ? Theme.ink : .secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.15)) { s.accent = item.rawValue }
                    }
                }
            }
            Text("按钮、进度条、徽章都会跟着换；「已到齐」的绿和「缺货」的红保持不变。")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }
        .card()
    }

    private var speechCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            RowLabel(title: "语音", symbol: "waveform")
            Toggle(isOn: Binding(get: { s.sfx },
                                 set: { s.sfx = $0 })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("查询提示音").font(.subheadline.weight(.medium))
                    Text("按住、出结果、取消各一声，安静时也能关")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }
            .tint(Theme.accent)

            Toggle(isOn: Binding(get: { s.concise },
                                 set: { s.concise = $0 })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("只播结论").font(.subheadline.weight(.medium))
                    Text("忙的时候只听一句「还差两家」，详细清单留在屏幕上看")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }
            .tint(Theme.accent)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("播报语速").font(.subheadline.weight(.medium))
                    Spacer()
                    Text(s.rateName)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Theme.accent)
                }
                HStack(spacing: 8) {
                    segButton("慢", s.speakRate == 0) { s.speakRate = 0 }
                    segButton("正常", s.speakRate == 1) { s.speakRate = 1 }
                    segButton("快", s.speakRate == 2) { s.speakRate = 2 }
                }
            }

            Button {
                speakSample()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "play.circle.fill")
                    Text("试听这句")
                    Spacer()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundColor(Theme.accent)
                .padding(.vertical, 9)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .background(Theme.accent.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .card()
    }

    /// 交互：手感上的几项，跟视觉无关但用起来差别很大
    private var interactionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            RowLabel(title: "交互", symbol: "hand.tap.fill")

            Toggle(isOn: Binding(get: { s.haptics },
                                 set: {
                                     s.haptics = $0
                                     if $0 { SoundPlayer.shared.tap() }
                                 })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("打勾轻震").font(.subheadline.weight(.medium))
                    Text("勾「已到齐」时手上有一记轻震，不用低头确认")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }
            .tint(Theme.accent)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("勾完自动收起").font(.subheadline.weight(.medium))
                    Text("菜品页里，一样菜的最后一家勾上后，展开的面板自己收回去")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { s.autoCollapse },
                                         set: { s.autoCollapse = $0 }))
                    .labelsHidden()
                    .tint(Theme.accent)
            }

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("顶部显示统计").font(.subheadline.weight(.medium))
                    Text("关掉后每页顶部少一块数字条，屏幕更干净")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { s.showStats },
                                         set: { s.showStats = $0 }))
                    .labelsHidden()
                    .tint(Theme.accent)
            }
        }
        .card()
    }

    private var dataCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            RowLabel(title: "数据", symbol: "internaldrive.fill", tint: Theme.ruby)

            HStack(spacing: 8) {
                dataTile("\(store.activeDays.count)", "天有数据")
                dataTile("\(totalRecords)", "条记录")
                dataTile("\(store.allStalls.count)", "个档口")
            }

            HStack {
                Text("今天已有记录")
                Spacer()
                Text("\(store.cells(on: today).count) 条")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(Theme.ink)
            }
            .font(.subheadline)

            Button {
                clearing = .day
            } label: {
                HStack {
                    Image(systemName: "trash")
                    Text("清除今天的数据")
                    Spacer()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundColor(Theme.ruby)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .background(Theme.ruby.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            Button {
                clearing = .all
            } label: {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text("清空全部数据")
                    Spacer()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.white)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .background(Theme.ruby)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .card()
    }

    /// 数据卡里的三格小数字
    private func dataTile(_ value: String, _ title: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(Theme.num(18, weight: .bold)).monospacedDigit()
                .foregroundColor(Theme.ink)
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(Color(.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            RowLabel(title: "关于", symbol: "info.circle.fill")
            HStack {
                Text("版本")
                Spacer()
                Text(versionText)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(.secondary)
            }
            .font(.subheadline)
            HStack {
                Text("默认打开")
                Spacer()
                Picker("", selection: Binding(get: { s.launchTab },
                                              set: { s.launchTab = $0 })) {
                    Text("目录").tag(0)
                    Text("查询").tag(1)
                    Text("统计").tag(2)
                    Text("分析").tag(3)
                }
                .pickerStyle(.menu)
                .tint(Theme.accent)
            }
            .font(.subheadline)

            Button {
                s.resetAll()
                show("已恢复默认设置")
            } label: {
                HStack {
                    Image(systemName: "arrow.counterclockwise")
                    Text("恢复默认设置")
                    Spacer()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundColor(Theme.ink.opacity(0.8))
                .padding(.vertical, 9)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .background(Color(.tertiarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            Text("货到分拣 · 数据都存在本机，录货查询不依赖网络")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }
        .card()
    }

    // MARK: - 小零件

    private func segButton(_ title: String, _ selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: selected ? .bold : .medium))
                .foregroundColor(selected ? .white : Theme.ink.opacity(0.75))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(selected ? AnyShapeStyle(Theme.amberGradient)
                                       : AnyShapeStyle(Color(.tertiarySystemGroupedBackground)))
                )
        }
        .buttonStyle(.plain)
    }

    private func show(_ text: String) {
        withAnimation(.easeOut(duration: 0.18)) { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            withAnimation(.easeIn(duration: 0.2)) { toast = nil }
        }
    }

    /// 试听：用当前的语速和音色说一句真正会用到的回答
    private func speakSample() {
        SpeechManager.preview.speak("举三这家的土豆已经到齐，还差两家没来。")
    }

    /// 本机一共多少条记录（数据卡里给个总账）
    private var totalRecords: Int {
        store.activeDays.reduce(0) { $0 + store.cells(on: $1).count }
    }

    private var versionText: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.19"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return b.isEmpty ? v : "\(v) (\(b))"
    }
}
