import SwiftUI
import UniformTypeIdentifiers

/// 每日录入：按菜品或按档口填写数量（斤）与备注，支持复制昨日、新增菜品/档口、导入文档与粘贴表格文字
struct EntryView: View {
    @EnvironmentObject var store: SortingStore
    /// 观察设置：换了底色/强调色当场生效
    @ObservedObject private var settings = AppSettings.shared
    @State private var date = Date()
    @State private var didInitDate = false
    @State private var mode = 0
    @State private var search = ""
    @State private var showAdd = false
    @State private var showAddItem = false
    @State private var showItems = false
    @State private var showImporter = false
    @State private var pending: SortingStore.ImportPayload? = nil
    @State private var showConfirm = false
    @State private var importMsg: String? = nil
    @State private var importing = false
    /// 按档口视图：只看还没标「已到齐」的档口
    @State private var onlyUnmarked = false
    /// 菜品目录里展开的这一行：就地勾各档口到齐，不用再进详情
    @State private var expandedItem: String? = nil
    /// 「还差谁没到齐」清单
    @State private var showMissing = false
    /// 算好的当日汇总：只在换日期 / 数据变了 / 勾了到齐时重算，body 刷新直接复用
    @State private var agg: DayAgg? = nil
    /// 列表真正渲染的行（筛选结果）：切「菜品 / 档口」时不用再算一遍，直接换数组
    @State private var itemRows: [ItemAgg] = []
    @State private var stallRows: [StallAgg] = []

    private var day: String { SortingStore.dayKey(of: date) }

    /// 菜品行用的汇总（纯数据，行视图不再自己去扫全表）
    struct ItemAgg: Identifiable {
        let id: String
        let stalls: Int
        let arrived: Int
        let total: Double
    }

    /// 档口行用的汇总
    struct StallAgg: Identifiable {
        let id: String
        let kinds: Int
        let total: Double
        let arrived: Bool
        let noData: Bool
    }

    /// 当日全部汇总：主卡、进度条、底栏、每一行都吃这一份，body 里只算一次
    struct DayAgg {
        var report: ArrivalInfo
        var marked: Int
        var noData: Int
        var count: Int
        var total: Double
        var items: [ItemAgg]
        var stalls: [StallAgg]
    }

    private func aggregate() -> DayAgg {
        let cells = store.cells(on: day)
        let report = store.arrivalReport(day: day)
        let arrivedSet = report.arrivedMarked
        let noDataSet = Set(report.noData)

        var byItem: [String: [Cell]] = [:]
        var byStall: [String: [Cell]] = [:]
        for c in cells {
            byItem[c.item, default: []].append(c)
            byStall[c.stall, default: []].append(c)
        }

        var items: [ItemAgg] = []
        items.reserveCapacity(byItem.count)
        for (item, list) in byItem {
            let names = Set(list.map { $0.stall })
            var arrived = 0
            for s in names where arrivedSet.contains(s) { arrived += 1 }
            let total = list.filter { $0.unit.isEmpty }.reduce(0) { $0 + $1.foodQty }
            items.append(ItemAgg(id: item, stalls: names.count, arrived: arrived, total: total))
        }
        // 跟「菜品」列表同样的顺序：先按词表，词表外的按现有顺序补在后面
        let order = store.allItems
        var pos: [String: Int] = [:]
        for (i, n) in order.enumerated() { pos[n] = i }
        items.sort { (pos[$0.id] ?? Int.max, $0.id) < (pos[$1.id] ?? Int.max, $1.id) }

        var stalls: [StallAgg] = []
        stalls.reserveCapacity(byStall.count)
        let names = Set(byStall.keys).union(report.expectedStalls)
        for stall in names {
            let list = byStall[stall] ?? []
            let total = list.filter { $0.unit.isEmpty }.reduce(0) { $0 + $1.foodQty }
            stalls.append(StallAgg(id: stall,
                                   kinds: Set(list.map { $0.item }).count,
                                   total: total,
                                   arrived: arrivedSet.contains(stall),
                                   noData: noDataSet.contains(stall)))
        }
        let stallOrder = store.allStalls
        var spos: [String: Int] = [:]
        for (i, n) in stallOrder.enumerated() { spos[n] = i }
        stalls.sort { (spos[$0.id] ?? Int.max, $0.id) < (spos[$1.id] ?? Int.max, $1.id) }

        return DayAgg(report: report,
                      marked: report.expectedStalls.filter { arrivedSet.contains($0) }.count,
                      noData: noDataSet.count,
                      count: cells.count,
                      total: store.dayTotal(day),
                      items: items,
                      stalls: stalls)
    }

    /// 重算汇总 + 刷新列表行，一次搞定（勾完到齐、换日期、导入完都走它）
    private func reload() {
        let a = aggregate()
        agg = a
        refreshRows(a)
    }

    /// 筛选只在这里算一次，body 里直接读缓存数组
    private func refreshRows(_ a: DayAgg) {
        itemRows = search.isEmpty
            ? a.items
            : a.items.filter { $0.id.localizedCaseInsensitiveContains(search) }
        var base = a.stalls
        if !search.isEmpty {
            // 搜档口名能搜到；搜菜名也能搜到——这个档口今天要了这货，就把这一行提出来
            let kw = search
            let withItem = Set(store.cells(on: day)
                .filter { $0.item.localizedCaseInsensitiveContains(kw) }
                .map { $0.stall })
            base = base.filter {
                $0.id.localizedCaseInsensitiveContains(kw) || withItem.contains($0.id)
            }
        }
        stallRows = onlyUnmarked ? base.filter { !$0.arrived } : base
    }

    var body: some View { content() }

    private func content() -> some View {
        // 有缓存就复用，避免每次刷新都把当天数据重新分组、排序一遍
        let a = agg ?? aggregate()
        return NavigationView {
            // 只留一份列表（按档口）。以前「菜品 / 档口」在同页切换，系统得对几十行做整段
            // 删除 + 插入，顶上那张带日期选择器的卡也跟着重建，怎么调都还是会顿一下。
            // 现在菜品单独一页，主页的数据源永远不变，切换这件事直接不存在了。
            listBody(a)
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                // 首次进入：今天没数据就自动跳到最近有数据的那天（含提前导入的明天/后天）
                if !didInitDate {
                    didInitDate = true
                    date = store.date(forDay: store.defaultDay)
                }
                reload()
            }
            .onChange(of: day) { _ in reload() }
            .onChange(of: store.dataSignature) { _ in reload() }
            // 分货记录一变（查询页勾了「已到」），目录里这家档口的到齐状态跟着变
            .onChange(of: store.pickSignature) { _ in reload() }
            .onChange(of: search) { _ in if let a = agg { refreshRows(a) } }
            .onChange(of: onlyUnmarked) { _ in if let a = agg { refreshRows(a) } }
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            date = Date()
                        } label: {
                            Label("今天 " + shortDay(SortingStore.dayKey(of: Date())), systemImage: "calendar")
                        }
                        if !store.activeDays.isEmpty {
                            Divider()
                            ForEach(store.activeDays.reversed(), id: \.self) { d in
                                Button {
                                    date = store.date(forDay: d)
                                } label: {
                                    Text(shortDay(d) + "（" + String(store.cells(on: d).count) + " 条）")
                                }
                            }
                        }
                    } label: {
                        Label("选择日期", systemImage: "calendar")
                    }
                    Menu {
                        Button { showAdd = true } label: { Label("新增档口", systemImage: "storefront") }
                        Button { showAddItem = true } label: { Label("新增菜品", systemImage: "leaf") }
                    } label: {
                        Label("新增", systemImage: "plus")
                    }
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { showImporter = true } label: { Label("导入表格", systemImage: "square.and.arrow.down") }
                        .disabled(importing)
                }
            }
            .sheet(isPresented: $showAdd) {
                AddNameView(isItem: false)
            }
            .sheet(isPresented: $showAddItem) {
                AddNameView(isItem: true)
            }
            .sheet(isPresented: $showItems, onDismiss: { reload() }) {
                ItemCatalogView(day: day)
                    .environmentObject(store)
            }
            .sheet(isPresented: $showConfirm) {
                if let payload = pending {
                    ImportConfirmView(payload: payload) {
                        confirmImport()
                    }
                }
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.json, .commaSeparatedText, .text,
                                                UTType(filenameExtension: "xls") ?? .data,
                                                UTType(filenameExtension: "xlsx") ?? .data],
                          allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    startImport(url: url)
                case .failure:
                    importMsg = "导入失败：无法读取所选文件。"
                }
            }
            .alert("导入结果", isPresented: Binding(get: { importMsg != nil },
                                                   set: { if !$0 { importMsg = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(importMsg ?? "") }
            .overlay {
                if importing {
                    ZStack {
                        Color.black.opacity(0.12).ignoresSafeArea()
                        VStack(spacing: 12) {
                            ProgressView()
                            Text("正在解析表格…")
                                .font(.subheadline)
                        }
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
        .sheet(isPresented: $showMissing, onDismiss: { reload() }) {
            MissingStallSheet(day: day)
                .environmentObject(store)
        }
    }


    /// 主页唯一的一份列表：按档口。数据源永远不变，所以不存在「切换卡顿」这回事
    private func listBody(_ a: DayAgg) -> some View {
            List {
                // 主卡：日期、总量、到齐环、三格小数字
                Section {
                    heroCard(a)
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 6, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                // 日期 / 搜索 / 菜品入口：合在一张卡里，不再几条白条堆着
                Section {
                    topCard(a)
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 2, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                // 还差谁没到齐：一条横幅，点进去只剩未到齐的档口
                if max(a.report.expectedStalls.count - a.marked, 0) > 0 {
                    Section {
                        missingBanner(a)
                            .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }

                Section {
                    arrivalRow(a)
                }

                Section(header: Text(search.isEmpty ? "档口" : "档口 · 搜到 \(stallRows.count) 家")) {
                    if stallRows.isEmpty { emptyRow() }
                    ForEach(stallRows) { row in
                        HStack(spacing: 10) {
                            // 行内点一下就打标，不用进详情
                            Button {
                                SoundPlayer.shared.tap()
                                store.toggleArrived(row.id, day: day)
                                reload()
                            } label: {
                                Image(systemName: row.arrived
                                      ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 22))
                                    .foregroundColor(row.arrived
                                                     ? Theme.jade : Color(.tertiaryLabel))
                            }
                            .buttonStyle(.borderless)

                            NavigationLink(destination: StallDetailView(stall: row.id, day: day)) {
                                StallRowView(row: row)
                            }
                        }
                    }
                }

                Section {
                } footer: {
                    Text("共 \(a.count) 条 · 合计 \(fmtQty(a.total)) 斤")
                        .font(.caption)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .listStyle(.insetGrouped)
    }

    // MARK: - 首页组件

    /// 顶部操作卡：日期 + 搜索 + 菜品入口，一张卡装完
    private func topCard(_ a: DayAgg) -> some View {
        VStack(spacing: 11) {
            HStack(spacing: 8) {
                Image(systemName: "calendar")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.amber)
                DatePicker("日期", selection: $date, displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .labelsHidden()
                Spacer(minLength: 4)
                Text(weekdayText(of: date))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
            }

            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 1)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.secondary)
                TextField("搜档口，也能搜菜品", text: $search)
                    .textFieldStyle(.plain)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                if !search.isEmpty {
                    Button {
                        search = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
            }

            // 菜品不再挤在这张列表里切换，改成单独一页：点进来才建，主页永远只吃一份数据
            Button {
                showItems = true
            } label: {
                HStack(spacing: 9) {
                    ZStack {
                        Circle()
                            .fill(Theme.jade.opacity(0.14))
                            .frame(width: 26, height: 26)
                        Image(systemName: "leaf.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Theme.jade)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("按菜品看")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Theme.ink)
                        Text("\(a.items.count) 样菜 · 合计 \(fmtQty(a.total)) 斤")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(Color(.tertiaryLabel))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color(.tertiarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .shadow(color: Color.black.opacity(0.05), radius: 10, x: 0, y: 4)
    }

    /// 右上角的「星期几」提示：日期选择器只显示月日，补一句让人不用心算
    private func weekdayText(of d: Date) -> String {
        weekdayFormatter.string(from: d)
    }

    /// 还差谁没到齐：一条横幅，点进去只剩没到齐的档口，一路打勾
    @ViewBuilder
    private func missingBanner(_ a: DayAgg) -> some View {
        let expected = a.report.expectedStalls.count
        let missing = max(expected - a.marked, 0)
        if missing > 0 {
            Button {
                showMissing = true
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(Theme.ruby.opacity(0.12))
                            .frame(width: 32, height: 32)
                        Image(systemName: "shippingbox.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Theme.ruby)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("还差 \(missing) 个档口没到齐")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(Theme.ink)
                        Text(a.report.unmarked.prefix(3).joined(separator: "、")
                             + (a.report.unmarked.count > 3 ? " 等" : ""))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(Color(.tertiaryLabel))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .shadow(color: Color.black.opacity(0.05), radius: 10, x: 0, y: 4)
            }
            .buttonStyle(.plain)
        }
    }

    /// 顶部主卡
    private func heroCard(_ a: DayAgg) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(shortDay(day))
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(.white.opacity(0.8))
                    Text("档口到货")
                        .font(.system(size: 25, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                    Text(a.count > 0
                         ? "\(a.count) 条记录 · 合计 \(fmtQty(a.total)) 斤"
                         : "还没有录入，用「导入表格」或「+」新增")
                        .font(.footnote)
                        .foregroundColor(.white.opacity(0.85))
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                arrivalRing(a)
            }

            if settings.showStats {
                HStack(spacing: 0) {
                    heroStat("菜品", "\(store.allItems.count)")
                    heroDivider
                    heroStat("档口", "\(store.allStalls.count)")
                    heroDivider
                    heroStat("未到齐", "\(max(a.report.expectedStalls.count - a.marked, 0))")
                }
            }
        }
        .padding(18)
        .background(Theme.heroGradient)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: Theme.amberDeep.opacity(0.30), radius: 18, x: 0, y: 10)
    }

    /// 右侧到齐环
    private func arrivalRing(_ a: DayAgg) -> some View {
        let total = max(a.report.expectedStalls.count, 1)
        let done = a.marked
        let ratio = min(max(Double(done) / Double(total), 0.001), 1)
        return ZStack {
            Circle()
                .stroke(Color.white.opacity(0.28), lineWidth: 7)
            Circle()
                .trim(from: 0, to: CGFloat(ratio))
                .stroke(Color.white, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(done)/\(a.report.expectedStalls.count)")
                    .font(Theme.num(15)).monospacedDigit()
                    .foregroundColor(.white)
                Text("到齐")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(.white.opacity(0.8))
            }
        }
        .frame(width: 76, height: 76)
    }

    private func heroStat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(Theme.num(18)).monospacedDigit()
                .foregroundColor(.white)
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.white.opacity(0.75))
        }
        .frame(maxWidth: .infinity)
    }

    private var heroDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.25))
            .frame(width: 1, height: 22)
    }

    /// 胶囊分段切换
    private var modeSwitch: some View {
        HStack(spacing: 4) {
            segmentButton("按菜品", 0)
            segmentButton("按档口", 1)
        }
        .padding(4)
        .background(Color(.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func segmentButton(_ title: String, _ tag: Int) -> some View {
        Button {
            // 只换数据、不给整张列表做插入/删除动画：
            // 以前这里包了 withAnimation，等于让系统给几十上百行播动画，切一次卡一次
            if mode != tag { mode = tag }
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(mode == tag ? .white : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(mode == tag ? Theme.amber : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    /// 按档口时的到齐进度条
    private func arrivalRow(_ a: DayAgg) -> some View {
        let expected = a.report.expectedStalls.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("已到齐 \(a.marked)/\(expected) 个档口")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(expected == 0
                                     ? .secondary
                                     : (a.marked == expected ? Theme.jade : Theme.amberDeep))
                Spacer()
                Toggle("只看未到齐", isOn: $onlyUnmarked)
                    .font(.subheadline)
                    .fixedSize()
                    .tint(Theme.amber)
            }
            ProgressView(value: Double(a.marked),
                         total: Double(max(expected, 1)))
                .tint(a.marked == expected && expected > 0
                      ? Theme.jade : Theme.amber)
            if a.noData > 0 {
                Text("其中 \(a.noData) 个整条还没录")
                    .font(.caption)
                    .foregroundColor(Theme.ruby)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - 菜品行（点开就地勾到齐）

    private func itemRow(_ row: ItemAgg) -> some View {
        let open = expandedItem == row.id
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    expandedItem = open ? nil : row.id
                }
            } label: {
                HStack(spacing: 8) {
                    ItemRowView(row: row)
                    if row.stalls > 0 {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(Color(.tertiaryLabel))
                            .rotationEffect(.degrees(open ? 180 : 0))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open {
                itemStallPanel(item: row.id)
                    .padding(.leading, 50)
                    .padding(.top, 6)
                    .padding(.bottom, 4)
            }
        }
        .padding(.vertical, 2)
    }

    /// 这一样菜的各个档口：一行一个圈，点一下就标这家货已到齐
    private func itemStallPanel(item: String) -> some View {
        let list = stallCells(of: item)
        return VStack(alignment: .leading, spacing: 9) {
            Text(list.isEmpty ? "今天没有档口要这货" : "勾一下＝这家档口货已到齐")
                .font(.caption2)
                .foregroundColor(.secondary)
            ForEach(list.indices, id: \.self) { i in
                let c = list[i]
                HStack(spacing: 9) {
                    Button {
                        store.toggleArrived(c.stall, day: day)
                        reload()
                    } label: {
                        Image(systemName: store.isArrived(c.stall, day: day)
                              ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20))
                            .foregroundColor(store.isArrived(c.stall, day: day)
                                             ? Theme.jade : Color(.tertiaryLabel))
                    }
                    .buttonStyle(.borderless)

                    Text(c.stall)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(store.isArrived(c.stall, day: day) ? .secondary : .primary)
                    if !c.note.isEmpty {
                        Text("（备注：\(c.note)）")
                            .font(.subheadline)
                            .foregroundColor(Theme.amberDeep)
                    }
                    Spacer(minLength: 6)
                    Text(qtyText(c))
                        .font(Theme.num(16, weight: .semibold)).monospacedDigit()
                        .foregroundColor(Theme.amberDeep)
                }
            }
            if !list.isEmpty {
                NavigationLink(destination: ItemDetailView(item: item, day: day)) {
                    HStack(spacing: 4) {
                        Text("看全部明细")
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundColor(Theme.amberDeep)
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
    }

    private func stallCells(of item: String) -> [Cell] {
        let list = store.cells(on: day).filter { $0.item == item }
        var pos: [String: Int] = [:]
        for (i, n) in store.allStalls.enumerated() { pos[n] = i }
        return list.sorted { (pos[$0.stall] ?? Int.max, $0.stall) < (pos[$1.stall] ?? Int.max, $1.stall) }
    }

    private func qtyText(_ c: Cell) -> String {
        c.unit.isEmpty ? fmtQty(c.qty) + " 斤" : fmtQty(c.qty) + c.unit
    }

    private func emptyRow() -> some View {
        VStack(spacing: 10) {
            Image(systemName: "tray")
                .font(.system(size: 30, weight: .light))
                .foregroundColor(Theme.amber.opacity(0.75))
            Text(search.isEmpty ? "这天还没有档口数据" : "没有搜到「\(search)」")
                .font(.subheadline.weight(.semibold))
            Text("左上「导入表格」批量写入，或右上「+」逐个新增")
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    // MARK: - 导入处理

    /// 文件导入：读取与解析全部在后台线程执行，界面只显示进度，不卡顿
    private func startImport(url: URL) {
        importing = true
        let stalls = store.allStalls
        let fallback = day
        Task.detached(priority: .userInitiated) {
            let outcome: Result<SortingStore.ImportPayload?, Error>
            do {
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url)
                let payload = try Self.parsePayload(data: data,
                                                    fileName: url.lastPathComponent,
                                                    stallNames: stalls,
                                                    fallbackDate: fallback)
                outcome = .success(payload)
            } catch {
                outcome = .failure(error)
            }
            await MainActor.run {
                importing = false
                switch outcome {
                case .success(let payload):
                    if let payload = payload {
                        pending = payload
                        showConfirm = true
                    } else {
                        importMsg = "没有识别到有效表格内容，请确认每行菜品在最前、后面是各档口数量。"
                    }
                case .failure(let error):
                    if let xlsError = error as? XlsReader.XlsError {
                        importMsg = "导入失败：\(xlsError.errorDescription ?? "无法解析该 .xls 文件")。可在 WPS/Excel 另存为 CSV 后再导入。"
                    } else if let xlsxError = error as? XlsxReader.XlsxError {
                        importMsg = "导入失败：\(xlsxError.errorDescription ?? "无法解析该 .xlsx 文件")。可在 WPS/Excel 另存为 CSV 后再导入。"
                    } else {
                        importMsg = "导入失败：文件格式无法识别。支持 .xls、.xlsx、.json、.csv 或制表符/逗号分隔的文本。"
                    }
                }
            }
        }
    }

    /// 后台执行：文件数据 → 导入载荷（json / xls / csv / 文本）
    nonisolated private static func parsePayload(data: Data, fileName: String,
                                               stallNames: [String],
                                               fallbackDate: String) throws -> SortingStore.ImportPayload? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if ext == "json" {
            return try JSONDecoder().decode(SortingStore.ImportPayload.self, from: data)
        }
        if ext == "xlsx" || XlsxReader.isZipFile(data) {
            let matrix = try XlsxReader.matrix(from: data)
            return TableParser.parse(matrix: matrix, stallNames: stallNames, fallbackDate: fallbackDate)
        }
        if ext == "xls" || XlsReader.isOleFile(data) {
            let matrix = try XlsReader.matrix(from: data)
            return TableParser.parse(matrix: matrix, stallNames: stallNames, fallbackDate: fallbackDate)
        }
        // csv / txt：UTF-8 优先，中文 GBK/GB18030 回退
        let decoded = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .gb18030)
        guard let text = decoded else { throw ImportError.decode }
        let matrix = TableParser.matrix(from: text)
        return TableParser.parse(matrix: matrix, stallNames: stallNames, fallbackDate: fallbackDate)
    }

    private func confirmImport() {
        guard let payload = pending else { return }
        let n = store.importDay(payload)
        if let d = SortingStore.date(fromKey: payload.date) { date = d }
        didInitDate = true
        pending = nil
        importMsg = "导入成功：\(payload.date)，共 \(n) 条，已切换到该日期。"
    }

    /// 2027-01-02 → 01-02
    private func shortDay(_ key: String) -> String {
        key.count >= 10 ? String(key.dropFirst(5)) : key
    }
}

private enum ImportError: Error { case decode }

/// 导入预览确认
struct ImportConfirmView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: SortingStore
    let payload: SortingStore.ImportPayload
    let onConfirm: () -> Void

    private var itemCount: Int { Set(payload.cells.map { $0.item }).count }
    private var stallCount: Int { Set(payload.cells.map { $0.stall }).count }
    private var totalQty: Double { payload.cells.filter { $0.unit.isEmpty }.reduce(0) { $0 + $1.qty } }
    private var packCells: [Cell] { payload.cells.filter { !$0.unit.isEmpty } }
    private var notedCells: Int { payload.cells.filter { !$0.note.isEmpty }.count }
    private var newStalls: [String] {
        let known = Set(store.allStalls)
        var seen = Set<String>()
        var out: [String] = []
        for c in payload.cells where !known.contains(c.stall) && !seen.contains(c.stall) {
            seen.insert(c.stall)
            out.append(c.stall)
        }
        return out
    }

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("本次识别")) {
                    row("日期", payload.date)
                    row("菜品", "\(itemCount) 种")
                    row("档口", "\(stallCount) 个")
                    row("条目", "\(payload.cells.count) 条")
                    row("合计", fmtQty(totalQty) + " 斤")
                    if !packCells.isEmpty {
                        row("包装格", "\(packCells.count) 条（按筐/捆/包等单位显示）")
                    }
                    if notedCells > 0 {
                        row("带备注", "\(notedCells) 条（如 30+40斤 的第二笔）")
                    }
                }
                if !packCells.isEmpty {
                    Section(header: Text("包装格示例")) {
                        Text(packCells.prefix(8).map { $0.item + " " + $0.stall + " " + fmtQty($0.qty) + $0.unit }.joined(separator: "、"))
                            .font(.footnote)
                        Text("包装格不计入斤数合计，但在目录、查询、播报里都会显示。")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                }
                if !newStalls.isEmpty {
                    Section(header: Text("将自动新增档口（\(newStalls.count) 个）")) {
                        Text(newStalls.joined(separator: "、"))
                            .font(.footnote)
                    }
                }
                Section {
                    Text("确认后将覆盖该日期已有数据。未识别到的新菜品/新档口会自动收录。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("导入确认")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认导入") {
                        dismiss()
                        onConfirm()
                    }
                }
            }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack { Text(k); Spacer(); Text(v).foregroundColor(Theme.amberDeep) }
    }
}

/// 某菜品 → 各档口数量
struct ItemDetailView: View {
    @EnvironmentObject var store: SortingStore
    let item: String
    let day: String
    @State private var search = ""

    private var stalls: [String] {
        store.allStalls.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        List {
            Section {
                HStack {
                    RowLabel(title: "合计", symbol: "equal.circle.fill", tint: Theme.amber)
                    Spacer()
                    Text(fmtQty(store.itemTotal(item, day: day)))
                        .font(Theme.num(24)).monospacedDigit()
                        .foregroundColor(Theme.amberDeep)
                    Text("斤")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                }
            }
            Section(header: Text("各档口数量（斤；筐/捆/包按单位显示），不填即为 0")) {
                ForEach(stalls, id: \.self) { stall in
                    CellRow(label: stall, item: item, stall: stall, day: day)
                }
            }
        }
        .navigationTitle(item)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "搜索档口")
    }
}

/// 某档口 → 各菜品数量
struct StallDetailView: View {
    @EnvironmentObject var store: SortingStore
    let stall: String
    let day: String
    @State private var search = ""

    private var items: [String] {
        store.allItems.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        List {
            Section {
                HStack {
                    RowLabel(title: "合计", symbol: "equal.circle.fill", tint: Theme.amber)
                    Spacer()
                    Text(fmtQty(store.stallTotal(stall, day: day)))
                        .font(Theme.num(24)).monospacedDigit()
                        .foregroundColor(Theme.amberDeep)
                    Text("斤")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                }
            }
            Section {
                Toggle(isOn: Binding(
                    get: { store.isArrived(stall, day: day) },
                    set: { store.setArrived(stall, day: day, on: $0) }
                )) {
                    Label("本档口货已到齐", systemImage: "shippingbox.fill")
                }
            } footer: {
                Text("录完这个档口的货后打开这个开关；查询页说「货都到齐了吗」就能看到还有哪些档口没到齐。")
                    .font(.caption)
            }
            Section(header: Text("各菜品数量（斤；筐/捆/包按单位显示），不填即为 0")) {
                ForEach(items, id: \.self) { item in
                    CellRow(label: item, item: item, stall: stall, day: day)
                }
            }
        }
        .navigationTitle(stall)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "搜索菜品")
    }
}

/// 单行录入：名称 + 数量（含单位）+ 备注（正常字号，不加小字）
struct CellRow: View {
    @EnvironmentObject var store: SortingStore
    let label: String
    let item: String
    let stall: String
    let day: String

    private var unit: String { store.unit(item: item, stall: stall, day: day) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(label)
                    .font(.subheadline.weight(.medium))
                Spacer()
                TextField("0", value: qtyBinding, format: .number)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .font(Theme.num(17, weight: .semibold)).monospacedDigit()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 78)
                Text(unit.isEmpty ? "斤" : unit)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.secondary)
                    .frame(width: 22, alignment: .leading)
            }
            HStack(spacing: 6) {
                Text("备注")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .frame(width: 34, alignment: .leading)
                TextField("第二笔斤数，如 40", text: noteBinding)
                    .textFieldStyle(.roundedBorder)
                    .font(.body)
                let n = store.note(item: item, stall: stall, day: day)
                if !n.isEmpty {
                    Text("（备注：\(n)）")
                        .font(.body.bold())
                        .foregroundColor(Theme.amberDeep)
                }
            }
        }
        .padding(.vertical, 3)
    }

    private var qtyBinding: Binding<Double> {
        Binding(
            get: { store.qty(item: item, stall: stall, day: day) },
            set: { store.setCell(item: item, stall: stall, day: day, qty: $0,
                                 note: store.note(item: item, stall: stall, day: day)) }
        )
    }

    private var noteBinding: Binding<String> {
        Binding(
            get: { store.note(item: item, stall: stall, day: day) },
            set: { store.setCell(item: item, stall: stall, day: day,
                                 qty: store.qty(item: item, stall: stall, day: day), note: $0) }
        )
    }
}

/// 新增菜品 / 档口
struct AddNameView: View {
    @EnvironmentObject var store: SortingStore
    @Environment(\.dismiss) private var dismiss
    let isItem: Bool
    @State private var name = ""

    var body: some View {
        NavigationView {
            Form {
                TextField(isItem ? "菜品名称" : "档口名称", text: $name)
            }
            .navigationTitle(isItem ? "新增菜品" : "新增档口")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加") {
                        if isItem { store.addItem(name) } else { store.addStall(name) }
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

/// 首字色块：像一线 App 的分类头像。
/// 菜品用方形、档口用圆形 —— 一眼就知道自己在哪一层，不用读字
struct Glyph: View {
    var char: String
    var tint: Color
    var round: Bool = false

    var body: some View {
        Text(String(char.prefix(1)))
            .font(.system(size: 16, weight: .bold, design: .rounded))
            .foregroundColor(.white)
            .frame(width: 38, height: 38)
            .background(
                LinearGradient(colors: [tint, tint.opacity(0.62)],
                               startPoint: .topLeading,
                               endPoint: .bottomTrailing)
            )
            .clipShape(GlyphShape(round: round))
    }
}

/// iOS 15 没有 AnyShape，自己做一个「方形 / 圆形」可切换的形状
struct GlyphShape: Shape {
    var round: Bool

    func path(in rect: CGRect) -> Path {
        if round {
            return Circle().path(in: rect)
        }
        return RoundedRectangle(cornerRadius: 11, style: .continuous).path(in: rect)
    }
}

/// 目录行：菜品（只吃算好的汇总，不自己扫全表）
struct ItemRowView: View {
    let row: EntryView.ItemAgg

    var body: some View {
        HStack(spacing: 12) {
            Glyph(char: row.id, tint: Theme.jade)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.id)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                Text(row.stalls == 0 ? "没有档口要这货" : "\(row.stalls) 个档口 · 已到 \(row.arrived)")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 6)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(row.total > 0 ? fmtQty(row.total) : "—")
                    .font(Theme.num(20, weight: .semibold)).monospacedDigit()
                    .foregroundColor(row.total > 0 ? Theme.amberDeep : Color(.tertiaryLabel))
                Text("斤")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// 目录行：档口
struct StallRowView: View {
    let row: EntryView.StallAgg

    var body: some View {
        HStack(spacing: 12) {
            Glyph(char: row.id, tint: Theme.amber, round: true)
            VStack(alignment: .leading, spacing: 4) {
                Text(row.id)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if row.noData {
                        tag("整条没录", Theme.ruby)
                    } else if row.kinds == 0 {
                        tag("没有货", .secondary)
                    } else {
                        Text("\(row.kinds) 种")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        if row.arrived { tag("已到齐", Theme.jade) }
                    }
                }
            }
            Spacer(minLength: 6)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(row.total > 0 ? fmtQty(row.total) : "—")
                    .font(Theme.num(20, weight: .semibold)).monospacedDigit()
                    .foregroundColor(row.total > 0 ? Theme.amberDeep : Color(.tertiaryLabel))
                Text("斤")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.14))
            .foregroundColor(color)
            .clipShape(Capsule())
    }
}


/// 「还差谁没到齐」清单：只列还没打勾的档口，一行一个圈，点完就消失
struct MissingStallSheet: View {
    let day: String
    @EnvironmentObject var store: SortingStore
    @Environment(\.dismiss) private var dismiss

    private var info: ArrivalInfo { store.arrivalReport(day: day) }
    private var missing: [String] {
        info.expectedStalls.filter { !info.arrivedMarked.contains($0) }
    }

    var body: some View {
        NavigationView {
            List {
                if missing.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 40))
                            .foregroundColor(Theme.jade)
                        Text("今天所有档口都到齐了")
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                ForEach(missing, id: \.self) { stall in
                    HStack(spacing: 12) {
                        Button {
                            SoundPlayer.shared.tap()
                            withAnimation(.easeInOut(duration: 0.15)) {
                                store.toggleArrived(stall, day: day)
                            }
                        } label: {
                            Image(systemName: "circle")
                                .font(.system(size: 22))
                                .foregroundColor(Color(.tertiaryLabel))
                        }
                        .buttonStyle(.borderless)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(stall)
                                .font(.body.weight(.semibold))
                                .foregroundColor(Theme.ink)
                            Text("\(store.stallList(stall, day: day).count) 样 · \(fmtQty(store.stallTotal(stall, day: day))) 斤")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("还没到齐（\(missing.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

/// 菜品页：目录里的菜品清单单独成一页。
/// 好处很直接——主页那份列表永远只有「档口」一种数据源，不再有切换，也就不存在切换卡顿。
/// 点一行展开，就能把这家货的各档口挨个勾成「已到齐」。
struct ItemCatalogView: View {
    @EnvironmentObject var store: SortingStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var settings = AppSettings.shared
    let day: String

    @State private var search = ""
    @State private var expandedItem: String? = nil

    var body: some View {
        NavigationView {
            List {
                Section {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.secondary)
                        TextField("搜菜名", text: $search)
                            .textFieldStyle(.plain)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                        if !search.isEmpty {
                            Button { search = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                } footer: {
                    Text("点一行展开，勾一下＝这家档口的货到齐了；勾完目录里那家会显示「已到齐」")
                        .font(.footnote)
                }

                Section(header: Text("菜品 · \(rows.count) 样")) {
                    if rows.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "tray")
                                .font(.system(size: 28, weight: .light))
                                .foregroundColor(Theme.jade.opacity(0.7))
                            Text(search.isEmpty ? "这天还没有菜品数据" : "没有搜到「\(search)」")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 26)
                    }
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 0) {
                            Button {
                                let same = expandedItem == row.id
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    expandedItem = same ? nil : row.id
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    ItemRowView(row: row)
                                    if row.stalls > 0 {
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundColor(Color(.tertiaryLabel))
                                            .rotationEffect(.degrees(expandedItem == row.id ? 180 : 0))
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if expandedItem == row.id {
                                panel(item: row.id)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("菜品")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - 数据

    private var rows: [EntryView.ItemAgg] {
        let cells = store.cells(on: day)
        let arrivedSet = Set(store.arrivedStalls(day))
        var byItem: [String: [Cell]] = [:]
        for c in cells { byItem[c.item, default: []].append(c) }
        var out: [EntryView.ItemAgg] = []
        out.reserveCapacity(byItem.count)
        for (item, list) in byItem {
            let names = Set(list.map { $0.stall })
            var arrived = 0
            for n in names where arrivedSet.contains(n) { arrived += 1 }
            let total = list.filter { $0.unit.isEmpty }.reduce(0) { $0 + $1.foodQty }
            out.append(EntryView.ItemAgg(id: item, stalls: names.count, arrived: arrived, total: total))
        }
        var pos: [String: Int] = [:]
        for (i, n) in store.allItems.enumerated() { pos[n] = i }
        out.sort { (pos[$0.id] ?? Int.max, $0.id) < (pos[$1.id] ?? Int.max, $1.id) }
        if !search.isEmpty {
            out = out.filter { $0.id.localizedCaseInsensitiveContains(search) }
        }
        return out
    }

    private func cells(of item: String) -> [Cell] {
        let list = store.cells(on: day).filter { $0.item == item }
        var pos: [String: Int] = [:]
        for (i, n) in store.allStalls.enumerated() { pos[n] = i }
        return list.sorted { (pos[$0.stall] ?? Int.max, $0.stall) < (pos[$1.stall] ?? Int.max, $1.stall) }
    }

    private func panel(item: String) -> some View {
        let list = cells(of: item)
        return VStack(alignment: .leading, spacing: 9) {
            Text(list.isEmpty ? "今天没有档口要这货" : "勾一下＝这家档口货已到齐")
                .font(.caption2)
                .foregroundColor(.secondary)
            ForEach(list.indices, id: \.self) { i in
                let c = list[i]
                HStack(spacing: 9) {
                    Button {
                        SoundPlayer.shared.tap()
                        store.toggleArrived(c.stall, day: day)
                        // 这货的最后一家也勾上了：面板自己收回去，省得手动点
                        if settings.autoCollapse,
                           cells(of: item).allSatisfy({ store.isArrived($0.stall, day: day) }) {
                            withAnimation(.easeInOut(duration: 0.16)) { expandedItem = nil }
                        }
                    } label: {
                        Image(systemName: store.isArrived(c.stall, day: day)
                              ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20))
                            .foregroundColor(store.isArrived(c.stall, day: day)
                                             ? Theme.jade : Color(.tertiaryLabel))
                    }
                    .buttonStyle(.borderless)

                    Text(c.stall)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(store.isArrived(c.stall, day: day) ? .secondary : .primary)
                    if !c.note.isEmpty {
                        Text("（备注：\(c.note)）")
                            .font(.subheadline)
                            .foregroundColor(Theme.amberDeep)
                    }
                    Spacer(minLength: 6)
                    Text(c.unit.isEmpty ? fmtQty(c.qty) + " 斤" : fmtQty(c.qty) + c.unit)
                        .font(Theme.num(16, weight: .semibold)).monospacedDigit()
                        .foregroundColor(Theme.amberDeep)
                }
            }
        }
        .padding(.leading, 50)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }
}

/// 「1月2日 周五」的格式化器：建一次就够，别每帧新建
private let weekdayFormatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "zh_CN")
    f.dateFormat = "M月d日 EEEE"
    return f
}()
