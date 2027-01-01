import SwiftUI

/// 统计：按日汇总总斤数、各档口斤数排行、各菜品斤数排行；可一键清除某日数据
struct StatsView: View {
    @EnvironmentObject var store: SortingStore
    @State private var date = Date()
    @State private var didInitDate = false
    @State private var showClearConfirm = false

    private var day: String { SortingStore.dayKey(of: date) }

    private var stallRank: [QueryRow] {
        store.allStalls
            .map { QueryRow(name: $0, qty: store.stallTotal($0, day: day), note: "") }
            .filter { $0.qty > 0 }
            .sorted { $0.qty > $1.qty }
    }

    private var itemRank: [QueryRow] {
        store.allItems
            .map { QueryRow(name: $0, qty: store.itemTotal($0, day: day), note: "") }
            .filter { $0.qty > 0 }
            .sorted { $0.qty > $1.qty }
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
                    let info = store.arrivalReport(day: day)
                    let done = info.expectedStalls.filter { store.isArrived($0, day: day) }.count
                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            StatTile(title: "当日总斤数",
                                     value: fmtQty(store.dayTotal(day)),
                                     unit: "斤",
                                     gradient: Theme.amberGradient)
                            StatTile(title: "有货菜品",
                                     value: "\(itemRank.count)",
                                     unit: "种")
                        }
                        HStack(spacing: 10) {
                            StatTile(title: "有货档口",
                                     value: "\(stallRank.count)",
                                     unit: "个")
                            StatTile(title: "已到齐",
                                     value: "\(done)/\(info.expectedStalls.count)",
                                     unit: "档口",
                                     tint: done == info.expectedStalls.count && !info.expectedStalls.isEmpty
                                            ? Theme.jade : Theme.amberDeep)
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
                    .listRowBackground(Color.clear)
                    let pack = store.packCount(day)
                    if pack > 0 {
                        summaryRow(title: "包装格", value: "\(pack) 条（筐/捆/包，不计斤）")
                    }
                    let pick = store.pickSummary(day: day)
                    if pick.count > 0 {
                        summaryRow(title: "分货记录", value: "\(pick.count) 笔（已分 \(pick.done)）")
                    }
                }
                if !stallRank.isEmpty {
                    Section(header: Text("各档口斤数")) {
                        ForEach(stallRank) { row in
                            HStack {
                                Text(row.name)
                                Spacer()
                                Text(fmtQty(row.qty) + " 斤")
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
                if !itemRank.isEmpty {
                    Section(header: Text("各菜品斤数")) {
                        ForEach(itemRank) { row in
                            HStack {
                                Text(row.name)
                                Spacer()
                                Text(fmtQty(row.qty) + " 斤")
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
                let info = store.arrivalReport(day: day)
                Section {
                    if info.stallsWithData.isEmpty {
                        Text("当日还没有录入数据")
                            .foregroundColor(.secondary)
                    } else {
                        let marked = info.expectedStalls.filter { store.isArrived($0, day: day) }.count
                        HStack {
                            Text("货已到齐")
                            Spacer()
                            Text("\(marked) / \(info.expectedStalls.count) 个档口")
                                .font(Theme.num(17, weight: .semibold))
                                .foregroundColor(marked == info.expectedStalls.count ? Theme.jade : Theme.amberDeep)
                        }
                        ProgressView(value: Double(marked), total: Double(max(info.expectedStalls.count, 1)))
                            .tint(marked == info.expectedStalls.count ? Theme.jade : Theme.amberDeep)
                        ForEach(info.expectedStalls, id: \.self) { s in
                            Button {
                                store.toggleArrived(s, day: day)
                            } label: {
                                HStack {
                                    Image(systemName: store.isArrived(s, day: day)
                                          ? "checkmark.circle.fill" : "circle")
                                        .foregroundColor(store.isArrived(s, day: day) ? Theme.jade : .secondary)
                                    Text(s)
                                        .foregroundColor(.primary)
                                    if !info.stallsWithData.contains(s) {
                                        Text("整条没录")
                                            .font(.caption)
                                            .foregroundColor(Theme.ruby)
                                    }
                                    Spacer()
                                    Text(fmtQty(store.stallTotal(s, day: day)) + " 斤")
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
                                ForEach(info.missing.indices, id: \.self) { i in
                                    let row = info.missing[i]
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
                    }
                } header: {
                    Text("到货核对（点档口标记「已到齐」）")
                }
                Section {
                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Label("一键清除当日数据", systemImage: "trash")
                    }
                    .disabled(store.cells(on: day).isEmpty)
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
            }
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
                Button("清除", role: .destructive) { store.clearDay(day) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将删除 \(day) 的全部记录，此操作不可恢复。确定清除吗？")
            }
        }
        .navigationViewStyle(.stack)
    }

    private func summaryRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .font(Theme.num(17, weight: .semibold))
                .foregroundColor(Theme.amberDeep)
        }
    }
}
