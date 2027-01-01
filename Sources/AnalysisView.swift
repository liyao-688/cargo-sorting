import SwiftUI

/// 数据分析：区间总量 + 迷你走势 + 每日柱图 + 档口/菜品排行（全部离线计算）
/// 性能要点：所有累加只在「区间变了」或「数据指纹变了」时算一次，
/// 点柱子、切排行分段都不会把全表重新扫一遍。
struct AnalysisView: View {
    @EnvironmentObject var store: SortingStore
    /// 观察设置：换了底色/强调色当场生效
    @ObservedObject private var settings = AppSettings.shared

    @State private var range = 0          // 0 近7天 / 1 近30天 / 2 全部
    @State private var tab = 0            // 0 档口 / 1 菜品
    @State private var selectedDay: String? = nil
    @State private var snap = Snapshot()

    // MARK: - 算好的数据

    struct Rank: Identifiable {
        let id: String
        let qty: Double
    }

    struct DoD {
        var cur: String
        var prev: String
        var delta: Double
        var pct: Double?
    }

    struct Snapshot {
        var days: [String] = []
        var totals: [Double] = []
        var total: Double = 0
        var avg: Double = 0
        var peakDay: String = ""
        var peakQty: Double = 0
        var stallCount: Int = 0
        var stalls: [Rank] = []
        var items: [Rank] = []
        var dod: DoD? = nil
    }

    private func rebuild() {
        var s = Snapshot()
        let all = store.activeDays

        let days: [String]
        if range == 2 {
            days = all
        } else {
            let n = range == 0 ? 7 : 30
            let cutoffDate = Calendar.current.date(byAdding: .day, value: -(n - 1), to: Date()) ?? Date()
            let cutoff = SortingStore.dayKey(of: cutoffDate)
            days = all.filter { $0 >= cutoff }
        }
        s.days = days

        var totals: [Double] = []
        totals.reserveCapacity(days.count)
        var sum = 0.0
        var peakIdx = -1
        for d in days {
            let v = store.dayTotal(d)
            totals.append(v)
            sum += v
            if peakIdx < 0 || v > totals[peakIdx] { peakIdx = totals.count - 1 }
        }
        s.totals = totals
        s.total = sum
        s.avg = days.isEmpty ? 0 : sum / Double(days.count)
        if peakIdx >= 0 && peakIdx < days.count {
            s.peakDay = days[peakIdx]
            s.peakQty = totals[peakIdx]
        }

        var stallSum: [String: Double] = [:]
        var itemSum: [String: Double] = [:]
        var stallSet = Set<String>()
        for d in days {
            for c in store.cells(on: d) {
                stallSet.insert(c.stall)
                guard c.unit.isEmpty else { continue }
                stallSum[c.stall, default: 0] += c.qty
                itemSum[c.item, default: 0] += c.qty
            }
        }
        s.stallCount = stallSet.count
        s.stalls = stallSum.map { Rank(id: $0.key, qty: $0.value) }.sorted { $0.qty > $1.qty }
        s.items = itemSum.map { Rank(id: $0.key, qty: $0.value) }.sorted { $0.qty > $1.qty }

        if all.count >= 2 {
            let cur = all[all.count - 1]
            let prev = all[all.count - 2]
            let c = store.dayTotal(cur)
            let p = store.dayTotal(prev)
            s.dod = DoD(cur: cur, prev: prev, delta: c - p, pct: p > 0 ? (c - p) / p * 100 : nil)
        }

        snap = s
    }

    // MARK: - 页面

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 14) {
                    rangeBar
                    heroCard
                    if snap.days.isEmpty {
                        emptyCard
                    } else {
                        metricGrid
                        chartCard
                        rankCard
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("数据分析")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { if snap.days.isEmpty { rebuild() } }
            .onChange(of: range) { _ in
                selectedDay = nil
                rebuild()
            }
            .onChange(of: store.dataSignature) { _ in rebuild() }
        }
        .navigationViewStyle(.stack)
    }

    private var rangeBar: some View {
        HStack(spacing: 4) {
            rangeButton("近 7 天", 0)
            rangeButton("近 30 天", 1)
            rangeButton("全部", 2)
        }
        .padding(4)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private func rangeButton(_ title: String, _ tag: Int) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) { range = tag }
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(range == tag ? .white : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(range == tag ? Theme.ink : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - 主卡

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("区间总量")
                        .font(.footnote.weight(.medium))
                        .foregroundColor(.white.opacity(0.68))
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(fmtQty(snap.total))
                            .font(Theme.num(36)).monospacedDigit()
                            .foregroundColor(.white)
                        Text("斤")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white.opacity(0.7))
                    }
                }
                Spacer(minLength: 8)
                if let d = snap.dod {
                    dodPill(d)
                }
            }

            sparkline

            HStack(spacing: 0) {
                heroItem("日均", fmtQty(snap.avg), "斤")
                heroDot
                heroItem("峰值", snap.peakQty > 0 ? fmtQty(snap.peakQty) : "—", snap.peakQty > 0 ? "斤" : "")
                heroDot
                heroItem("有货", "\(snap.days.count)", "天")
            }
        }
        .padding(18)
        .background(Theme.inkGradient)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: Color.black.opacity(0.20), radius: 16, x: 0, y: 9)
    }

    private func dodPill(_ d: DoD) -> some View {
        let up = d.delta >= 0
        let text: String = d.pct.map { String(format: "%+.1f%%", $0) } ?? (up ? "新增" : "—")
        return VStack(alignment: .trailing, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: up ? "arrow.up.right" : "arrow.down.right")
                    .font(.system(size: 10, weight: .bold))
                Text(text)
                    .font(Theme.num(13, weight: .semibold)).monospacedDigit()
            }
            .foregroundColor(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background((up ? Theme.jade : Theme.ruby).opacity(0.85))
            .clipShape(Capsule())
            Text("较 " + shortDay(d.prev))
                .font(.system(size: 9))
                .foregroundColor(.white.opacity(0.55))
        }
    }

    private func heroItem(_ title: String, _ value: String, _ unit: String) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(Theme.num(17)).monospacedDigit()
                    .foregroundColor(.white)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.white.opacity(0.6))
                }
            }
            Text(title)
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity)
    }

    private var heroDot: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 1, height: 22)
    }

    // MARK: - 迷你走势

    private var sparkline: some View {
        let vals = Array(snap.totals.suffix(30))
        let maxV = vals.max() ?? 0
        return GeometryReader { geo in
            ZStack {
                if vals.count >= 2 {
                    sparkArea(vals, maxV: maxV, size: geo.size)
                        .fill(LinearGradient(colors: [Theme.amber.opacity(0.42), Theme.amber.opacity(0.02)],
                                             startPoint: .top, endPoint: .bottom))
                    sparkLine(vals, maxV: maxV, size: geo.size)
                        .stroke(Theme.amber, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                } else if vals.count == 1 {
                    Circle()
                        .fill(Theme.amber)
                        .frame(width: 6, height: 6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .frame(height: 58)
    }

    private func sparkLine(_ vals: [Double], maxV: Double, size: CGSize) -> Path {
        var p = Path()
        let n = vals.count
        guard n > 0, size.width > 0 else { return p }
        let step = n > 1 ? size.width / CGFloat(n - 1) : size.width
        for i in 0..<n {
            let x = CGFloat(i) * step
            let ratio = maxV > 0 ? CGFloat(vals[i] / maxV) : 0
            let y = size.height - size.height * 0.88 * ratio
            if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
        }
        return p
    }

    private func sparkArea(_ vals: [Double], maxV: Double, size: CGSize) -> Path {
        var p = sparkLine(vals, maxV: maxV, size: size)
        guard !vals.isEmpty, size.width > 0 else { return p }
        p.addLine(to: CGPoint(x: size.width, y: size.height))
        p.addLine(to: CGPoint(x: 0, y: size.height))
        p.closeSubpath()
        return p
    }

    // MARK: - 四格数据

    private var metricGrid: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                metricCard("峰值日", snap.peakDay.isEmpty ? "—" : shortDay(snap.peakDay),
                           snap.peakQty > 0 ? fmtQty(snap.peakQty) + " 斤" : "无数据", Theme.amberDeep)
                metricCard("有货天数", "\(snap.days.count)", "天", Theme.jade)
            }
            HStack(spacing: 10) {
                metricCard("日均", fmtQty(snap.avg), "斤 / 天", Theme.ink)
                metricCard("在干档口", "\(snap.stallCount)", "个", Theme.ruby)
            }
        }
    }

    private func metricCard(_ title: String, _ value: String, _ sub: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundColor(.secondary)
            Text(value)
                .font(Theme.num(22)).monospacedDigit()
                .foregroundColor(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(sub)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(tint.opacity(0.14), lineWidth: 1)
        )
    }

    // MARK: - 每日柱图

    private var chartCard: some View {
        let totals = Array(snap.totals.suffix(31))
        let labels = Array(snap.days.suffix(31))
        let maxQ = totals.max() ?? 0
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("每日走势")
                    .font(.headline)
                Spacer()
                if let sel = selectedDay, let i = labels.firstIndex(of: sel) {
                    Text(shortDay(sel) + " · " + fmtQty(totals[i]) + " 斤")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Theme.amberDeep)
                } else {
                    Text("点柱子看数值")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            GeometryReader { geo in
                let n = totals.count
                let gap: CGFloat = n > 16 ? 2 : 5
                let barW = max(3, (geo.size.width - CGFloat(max(n - 1, 0)) * gap) / CGFloat(max(n, 1)))
                let h = geo.size.height
                HStack(alignment: .bottom, spacing: gap) {
                    ForEach(0..<n, id: \.self) { i in
                        let on = selectedDay == labels[i]
                        VStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(on
                                      ? LinearGradient(colors: [Theme.amberDeep, Theme.amber],
                                                       startPoint: .bottom, endPoint: .top)
                                      : LinearGradient(colors: [Theme.ink.opacity(0.35), Theme.ink.opacity(0.75)],
                                                       startPoint: .bottom, endPoint: .top))
                                .frame(width: barW,
                                       height: max(3, (h - 14) * CGFloat(maxQ > 0 ? totals[i] / maxQ : 0)))
                            Text(dayLabel(labels[i]))
                                .font(.system(size: 7))
                                .foregroundColor(on ? Theme.amberDeep : .secondary)
                                .frame(width: barW)
                                .lineLimit(1)
                        }
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectedDay = on ? nil : labels[i]
                        }
                    }
                }
                .frame(width: geo.size.width, height: h, alignment: .bottomLeading)
            }
            .frame(height: 168)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: - 排行

    private var rankCard: some View {
        let list = tab == 0 ? snap.stalls : snap.items
        let top = snap.total
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("斤数排行")
                    .font(.headline)
                Spacer()
                tabSwitch
            }

            if list.isEmpty {
                Text("这段时间还没有按斤记录的货")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 18)
            } else {
                let shown = Array(list.prefix(12))
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, r in
                    rankRow(rank: i + 1, name: r.id, qty: r.qty, total: top)
                }
                if list.count > shown.count {
                    Text("还有 " + String(list.count - shown.count) + " 个没显示")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(.top, 2)
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var tabSwitch: some View {
        HStack(spacing: 2) {
            miniTab("档口", 0)
            miniTab("菜品", 1)
        }
        .padding(3)
        .background(Color(.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func miniTab(_ title: String, _ tag: Int) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) { tab = tag }
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundColor(tab == tag ? .white : .secondary)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(tab == tag ? Theme.amber : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    private func rankRow(rank: Int, name: String, qty: Double, total: Double) -> some View {
        let maxQ = tab == 0 ? (snap.stalls.first?.qty ?? 1) : (snap.items.first?.qty ?? 1)
        let ratio = maxQ > 0 ? CGFloat(qty / maxQ) : 0
        let share = total > 0 ? qty / total * 100 : 0
        return VStack(spacing: 5) {
            HStack(spacing: 8) {
                Text("\(rank)")
                    .font(Theme.num(11)).monospacedDigit()
                    .foregroundColor(rank <= 3 ? .white : .secondary)
                    .frame(width: 18, height: 18)
                    .background(
                        Circle().fill(rank <= 3 ? medalColor(rank) : Color.primary.opacity(0.06))
                    )
                Text(name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(fmtQty(qty))
                    .font(Theme.num(14, weight: .semibold)).monospacedDigit()
                    .foregroundColor(Theme.amberDeep)
                Text(String(format: "%.1f%%", share))
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .frame(width: 42, alignment: .trailing)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.05))
                        .frame(height: 6)
                    Capsule()
                        .fill(rank <= 3
                              ? LinearGradient(colors: [Theme.amberDeep, Theme.amber],
                                               startPoint: .leading, endPoint: .trailing)
                              : LinearGradient(colors: [Theme.ink.opacity(0.32), Theme.ink.opacity(0.5)],
                                               startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(6, geo.size.width * ratio), height: 6)
                }
            }
            .frame(height: 6)
        }
        .padding(.vertical, 3)
    }

    private func medalColor(_ rank: Int) -> Color {
        if rank == 1 { return Theme.amberDeep }
        if rank == 2 { return Theme.amber }
        return Theme.ink
    }

    // MARK: - 空状态

    private var emptyCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 34, weight: .light))
                .foregroundColor(Theme.amber.opacity(0.7))
            Text("这段时间还没有数据")
                .font(.subheadline.weight(.semibold))
            Text("先在「目录」录入或导入表格，这里会自动出图和排行")
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: - 小工具

    private func shortDay(_ key: String) -> String {
        key.count >= 10 ? String(key.dropFirst(5)) : key
    }

    private func dayLabel(_ key: String) -> String {
        guard key.count >= 10 else { return key }
        let dd = String(key.suffix(2))
        return dd == "01" ? String(key.dropFirst(5)) : dd
    }
}
