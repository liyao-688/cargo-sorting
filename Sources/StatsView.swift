import SwiftUI

/// 统计：当天总斤数、档口/菜品斤数排行、到货核对、一键清除
/// 性能要点：整页只扫一遍当日数据，算好的结果存在 snapshot 里；
/// 勾选、滚动、展开都不会再逐行去扫全表。
struct StatsView: View {
    @EnvironmentObject var store: SortingStore
    /// 观察设置：换了底色/强调色当场生效
    @ObservedObject private var settings = AppSettings.shared

    @State private var date = Date()
    @State private var didInitDate = false
    @State private var showClearConfirm = false
    @State private var snap = Snapshot()

    private var day: String { SortingStore.dayKey(of: date) }

    struct Rank: Identifiable {
        let id: String
        let qty: Double
    }

    struct Snapshot {
        var total: Double = 0
        var packCells: Int = 0
        var picksCount: Int = 0
        var picksDone: Int = 0
        var stalls: [Rank] = []
        var items: [Rank] = []
        var stallTotals: [String: Double] = [:]
        var arrival: ArrivalInfo? = nil
        var arrivedSet: Set<String> = []
    }

    private func rebuild() {
        var s = Snapshot()
        var stallSum: [String: Double] = [:]
        var itemSum: [String: Double] = [:]
        var total = 0.0
        var pack = 0

        // 只扫这一遍
        for c in store.cells(on: day) {
            if c.unit.isEmpty {
                total += c.qty
                stallSum[c.stall, default: 0] += c.qty
                itemSum[c.item, default: 0] += c.qty
            } else {
                pack += 1
            }
        }

        s.total = total
        s.packCells = pack
        s.stallTotals = stallSum
        s.stalls = stallSum.map { Rank(id: $0.key, qty: $0.value) }.sorted { $0.qty > $1.qty }
        s.items = itemSum.map { Rank(id: $0.key, qty: $0.value) }.sorted { $0.qty > $1.qty }

        let info = store.arrivalReport(day: day)
        s.arrival = info
        s.arrivedSet = Set(info.arrivedMarked)

        let pick = store.pickSummary(day: day)
        s.picksCount = pick.count
        s.picksDone = pick.done

        snap = s
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Theme.amber)
                        // 不限今天以前：明天/后天的表也能直接统计
                        DatePicker("日期", selection: $date, displayedComponents: .date)
                            .datePickerStyle(.compact)
                        Spacer()
                        if day != SortingStore.dayKey(of: Date()) {
                            Button("今天") { date = Date() }
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Theme.amber.opacity(0.13))
                                .foregroundColor(Theme.amberDeep)
                                .clipShape(Capsule())
                        }
                    }
                }

                Section {
                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            StatTile(title: "当日总斤数",
                                     value: fmtQty(snap.total),
                                     unit: "斤",
                                     gradient: Theme.amberGradient)
                            StatTile(title: "有货菜品",
                                     value: "\(snap.items.count)",
                                     unit: "种")
                        }
                        HStack(spacing: 10) {
                            StatTile(title: "有货档口",
                                     value: "\(snap.stalls.count)",
                                     unit: "个")
                            StatTile(title: "已到齐",
                                     value: "\(snap.arrivedSet.count)/\(snap.arrival?.expectedStalls.count ?? 0)",
                                     unit: "档口",
                                     tint: isAllArrived ? Theme.jade : Theme.amberDeep)
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
                    .listRowBackground(Color.clear)

                    if snap.packCells > 0 {
                        summaryRow(title: "包装格", value: "\(snap.packCells) 条（筐/捆/包，不计斤）")
                    }
                    if snap.picksCount > 0 {
                        summaryRow(title: "已到货记录", value: "\(snap.picksCount) 笔（已到 \(snap.picksDone)）")
                    }
                }

                if !snap.stalls.isEmpty {
                    Section(header: Text("各档口斤数")) {
                        ForEach(snap.stalls) { row in
                            rankRow(row)
                        }
                    }
                }
                if !snap.items.isEmpty {
                    Section(header: Text("各菜品斤数")) {
                        ForEach(snap.items) { row in
                            rankRow(row)
                        }
                    }
                }

                arrivalSection

                Section {
                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Label("一键清除当日数据", systemImage: "trash")
                    }
                    .disabled(snap.total == 0 && snap.packCells == 0 && (snap.arrival?.totalCells ?? 0) == 0)
                } footer: {
                    Text("清除后不可恢复，请谨慎操作。")
                }
            }
            .navigationTitle("统计")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if !didInitDate {
                    didInitDate = true
                    date = store.date(forDay: store.defaultDay)
                }
                rebuild()
            }
            .onChange(of: day) { _ in rebuild() }
            .onChange(of: store.dataSignature) { _ in rebuild() }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button { date = Date() } label: { Label("今天", systemImage: "calendar") }
                        if !store.activeDays.isEmpty {
                            Divider()
                            ForEach(store.activeDays.reversed(), id: \.self) { d in
                                Button {
                                    date = store.date(forDay: d)
                                } label: {
                                    Text(String(d.dropFirst(5)) + "（" + String(store.cells(on: d).count) + " 条）")
                                }
                            }
                        }
                    } label: {
                        Label("选择日期", systemImage: "calendar")
                    }
                }
            }
            .alert("清除当日数据", isPresented: $showClearConfirm) {
                Button("清除", role: .destructive) {
                    store.clearDay(day)
                    rebuild()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将删除 \(day) 的全部记录，此操作不可恢复。确定清除吗？")
            }
        }
        .navigationViewStyle(.stack)
    }

    private var isAllArrived: Bool {
        guard let info = snap.arrival, !info.expectedStalls.isEmpty else { return false }
        return snap.arrivedSet.count >= info.expectedStalls.count
    }

    private func rankRow(_ row: Rank) -> some View {
        HStack {
            Text(row.id)
            Spacer()
            Text(fmtQty(row.qty) + " 斤")
                .foregroundColor(.secondary)
        }
    }

    // MARK: - 到货核对

    @ViewBuilder
    private var arrivalSection: some View {
        if let info = snap.arrival, !info.stallsWithData.isEmpty {
            Section {
                HStack {
                    Text("货已到齐")
                    Spacer()
                    Text("\(snap.arrivedSet.count) / \(info.expectedStalls.count) 个档口")
                        .font(Theme.num(17, weight: .semibold)).monospacedDigit()
                        .foregroundColor(isAllArrived ? Theme.jade : Theme.amberDeep)
                }
                ProgressView(value: Double(snap.arrivedSet.count),
                             total: Double(max(info.expectedStalls.count, 1)))
                    .tint(isAllArrived ? Theme.jade : Theme.amberDeep)

                ForEach(info.expectedStalls, id: \.self) { s in
                    let arrived = snap.arrivedSet.contains(s)
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            store.toggleArrived(s, day: day)
                            rebuild()
                        }
                    } label: {
                        HStack {
                            Image(systemName: arrived ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(arrived ? Theme.jade : .secondary)
                            Text(s)
                                .foregroundColor(.primary)
                            if !info.stallsWithData.contains(s) {
                                Text("整条没录")
                                    .font(.caption)
                                    .foregroundColor(Theme.ruby)
                            }
                            Spacer()
                            Text(fmtQty(snap.stallTotals[s] ?? 0) + " 斤")
                                .foregroundColor(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }

                if !info.notedOnly.isEmpty {
                    // 缺斤是最容易漏的，常驻显示
                    Text("还有 \(info.notedOnly.count) 条只写了备注、没写斤数")
                        .font(.subheadline)
                        .foregroundColor(Theme.amberDeep)
                }
                if !info.missing.isEmpty {
                    // 换季、档口当天没要货都会算成「少」，容易天天误报：降级成点开才看
                    DisclosureGroup {
                        ForEach(Array(info.missing.enumerated()), id: \.offset) { _, row in
                            Text("· " + row.name + "（上次 " + fmtQty(row.qty) + " 斤）")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                    } label: {
                        Text("比上一日少 \(info.missing.count) 样（点开看）")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                }
            } header: {
                Text("到货核对（点档口标记「已到齐」）")
            }
        } else {
            Section {
                Text("当日还没有录入数据")
                    .foregroundColor(.secondary)
            } header: {
                Text("到货核对")
            }
        }
    }

    private func summaryRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .font(Theme.num(17, weight: .semibold)).monospacedDigit()
                .foregroundColor(Theme.amberDeep)
        }
    }
}
