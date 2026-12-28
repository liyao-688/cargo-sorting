import SwiftUI

/// 数据分析：多日趋势、日均/峰值、环比、档口与菜品占比排行（完全离线计算）
struct AnalysisView: View {
    @EnvironmentObject var store: SortingStore
    @State private var range = 0   // 0 近7天 / 1 近30天 / 2 全部
    @State private var selectedDay: String? = nil

    // MARK: - 数据

    private var allActiveDays: [String] {
        store.days.keys.filter { !(store.days[$0] ?? []).isEmpty }.sorted()
    }

    private var days: [String] {
        let all = allActiveDays
        if range == 2 { return all }
        let n = range == 0 ? 7 : 30
        let cutoff = SortingStore.dayKey(of: Calendar.current.date(byAdding: .day, value: -(n - 1), to: Date()) ?? Date())
        return all.filter { $0 >= cutoff }
    }

    private var dayTotals: [(day: String, qty: Double)] {
        days.map { ($0, store.dayTotal($0)) }
    }
    private var totalQty: Double { dayTotals.reduce(0) { $0 + $1.qty } }
    private var avgQty: Double { days.isEmpty ? 0 : totalQty / Double(days.count) }
    private var peak: (day: String, qty: Double)? { dayTotals.max { $0.qty < $1.qty } }

    /// 环比：最近一个有数据的日子 vs 再往前一个有数据的日子
    private var dod: (cur: String, prev: String, delta: Double, pct: Double?)? {
        let all = allActiveDays
        guard let cur = all.last, let prev = all.dropLast().last else { return nil }
        let c = store.dayTotal(cur), p = store.dayTotal(prev)
        return (cur, prev, c - p, p > 0 ? (c - p) / p * 100 : nil)
    }

    private var stallRank: [(name: String, qty: Double)] {
        var sums: [String: Double] = [:]
        for d in days { for c in store.cells(on: d) { sums[c.stall, default: 0] += c.qty } }
        return sums.filter { $0.value > 0 }.map { (name: $0.key, qty: $0.value) }.sorted { $0.qty > $1.qty }
    }

    private var itemRank: [(name: String, qty: Double)] {
        var sums: [String: Double] = [:]
        for d in days { for c in store.cells(on: d) { sums[c.item, default: 0] += c.qty } }
        return sums.filter { $0.value > 0 }.map { (name: $0.key, qty: $0.value) }.sorted { $0.qty > $1.qty }
    }

    // MARK: - 界面

    var body: some View {
        NavigationView {
            List {
                Section {
                    Picker("", selection: $range) {
                        Text("近7天").tag(0)
                        Text("近30天").tag(1)
                        Text("全部").tag(2)
                    }
                    .pickerStyle(.segmented)
                }

                if days.isEmpty {
                    Section {
                        Text("该时间段还没有数据，先在「录入」填写或导入表格。")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                } else {
                    Section(header: Text("总览")) {
                        summaryRow("总斤数", fmtQty(totalQty) + " 斤")
                        summaryRow("日均", fmtQty(avgQty) + " 斤")
                        summaryRow("有货天数", "\(days.count) 天")
                        if let p = peak {
                            summaryRow("峰值日", shortDay(p.day) + " · " + fmtQty(p.qty) + " 斤")
                        }
                    }

                    if let d = dod {
                        Section(header: Text("环比（最近两个有货日）")) {
                            HStack {
                                Text(shortDay(d.cur) + " 比 " + shortDay(d.prev))
                                Spacer()
                                Text((d.delta >= 0 ? "+" : "") + fmtQty(d.delta) + " 斤")
                                    .font(.headline)
                                    .foregroundColor(d.delta >= 0 ? .green : .red)
                            }
                            if let pct = d.pct {
                                HStack {
                                    Text("变化幅度")
                                    Spacer()
                                    Text(String(format: "%+.1f%%", pct))
                                        .foregroundColor(pct >= 0 ? .green : .red)
                                }
                            }
                        }
                    }

                    Section(header: Text("每日趋势（点柱子看数值）")) {
                        columnChart
                    }

                    if !stallRank.isEmpty {
                        Section(header: Text("档口占比（前15）")) {
                            let maxQ = stallRank.first?.qty ?? 0
                            ForEach(stallRank.prefix(15), id: \.name) { r in
                                barRow(r.name, r.qty, maxQ, totalQty > 0 ? r.qty / totalQty * 100 : nil)
                            }
                        }
                    }

                    if !itemRank.isEmpty {
                        Section(header: Text("菜品占比（前20）")) {
                            let maxQ = itemRank.first?.qty ?? 0
                            ForEach(itemRank.prefix(20), id: \.name) { r in
                                barRow(r.name, r.qty, maxQ, totalQty > 0 ? r.qty / totalQty * 100 : nil)
                            }
                        }
                    }
                }
            }
            .navigationTitle("数据分析")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: range) { _ in selectedDay = nil }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - 组件

    private func shortDay(_ key: String) -> String {
        key.count >= 10 ? String(key.dropFirst(5)) : key
    }

    /// 柱状图横轴标签：只显示“日”，月初显示“月/日”
    private func dayLabel(_ key: String) -> String {
        guard key.count >= 10 else { return key }
        let dd = String(key.suffix(2))
        return dd == "01" ? String(key.dropFirst(5)) : dd
    }

    /// 每日趋势柱状图：纯 SwiftUI 绘制，点柱子查看当天数值
    private var columnChart: some View {
        let totals = Array(dayTotals.suffix(31))
        let maxQ = totals.map { $0.qty }.max() ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            if let sel = selectedDay, let t = totals.first(where: { $0.day == sel }) {
                Text(shortDay(t.day) + " · " + fmtQty(t.qty) + " 斤")
                    .font(.subheadline.bold())
                    .foregroundColor(.orange)
            } else if let last = totals.last {
                Text("最近：" + shortDay(last.day) + " · " + fmtQty(last.qty) + " 斤")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            GeometryReader { geo in
                let n = totals.count
                let gap: CGFloat = n > 15 ? 2 : 6
                let colW = max(4, (geo.size.width - CGFloat(max(n - 1, 0)) * gap) / CGFloat(max(n, 1)))
                HStack(alignment: .bottom, spacing: gap) {
                    ForEach(totals, id: \.day) { t in
                        VStack(spacing: 2) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(selectedDay == t.day ? Color.orange : Color.orange.opacity(0.6))
                                .frame(width: colW,
                                       height: max(2, (geo.size.height - 16) * CGFloat(maxQ > 0 ? t.qty / maxQ : 0)))
                            Text(dayLabel(t.day))
                                .font(.system(size: 7))
                                .foregroundColor(.secondary)
                                .frame(width: colW)
                                .lineLimit(1)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectedDay = (selectedDay == t.day ? nil : t.day)
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
            }
            .frame(height: 180)
        }
        .padding(.vertical, 4)
    }

    private func summaryRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .font(.headline)
                .foregroundColor(.orange)
        }
    }

    /// 名称 + 数量 + 占比 + 比例条
    private func barRow(_ name: String, _ qty: Double, _ maxQty: Double, _ share: Double?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(name).font(.subheadline)
                Spacer()
                Text(fmtQty(qty) + " 斤" + (share.map { String(format: " · %.1f%%", $0) } ?? ""))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.orange.opacity(0.75))
                    .frame(width: max(2, geo.size.width * CGFloat(maxQty > 0 ? qty / maxQty : 0)))
            }
            .frame(height: 6)
        }
        .padding(.vertical, 2)
    }
}