import SwiftUI
import UniformTypeIdentifiers

/// 每日录入：按菜品或按档口填写数量（斤）与备注，支持复制昨日、新增菜品/档口、导入文档与粘贴表格文字
struct EntryView: View {
    @EnvironmentObject var store: SortingStore
    @State private var date = Date()
    @State private var didInitDate = false
    @State private var mode = 0
    @State private var search = ""
    @State private var showAdd = false
    @State private var showImporter = false
    @State private var pending: SortingStore.ImportPayload? = nil
    @State private var showConfirm = false
    @State private var importMsg: String? = nil
    @State private var importing = false
    /// 按档口视图：只看还没标「已到齐」的档口
    @State private var onlyUnmarked = false

    private var day: String { SortingStore.dayKey(of: date) }

    /// 当前日期有多少条记录，直接显示在顶部，跨日期看得见
    private var dayCount: Int { store.cells(on: day).count }

    /// 这天「应该有货」的档口（当日有数据的 + 上一个有数据日的），以及其中已标到齐的数量
    private var expectedStalls: [String] { store.arrivalReport(day: day).expectedStalls }
    private var markedStallCount: Int { expectedStalls.filter { store.isArrived($0, day: day) }.count }
    /// 上一天有货、这天一条都没录的档口数——漏录会藏在这里
    private var noDataCount: Int { store.arrivalReport(day: day).noData.count }

    private var filteredItems: [String] {
        store.allItems.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
    }
    private var filteredStalls: [String] {
        let base = store.allStalls.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
        return onlyUnmarked ? base.filter { !store.isArrived($0, day: day) } : base
    }

    var body: some View {
        NavigationView {
            List {
                // 主卡：日期、总量、到齐环、三格小数字
                Section {
                    heroCard
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 6, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                // 日期 / 搜索 / 视图切换
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Theme.amber)
                        DatePicker("日期", selection: $date, displayedComponents: .date)
                            .datePickerStyle(.compact)
                        Spacer()
                        if day != SortingStore.dayKey(of: Date()) {
                            Button("今天") { date = Date() }
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Theme.amber.opacity(0.14))
                                .foregroundColor(Theme.amberDeep)
                                .clipShape(Capsule())
                        }
                    }
                    .listRowSeparator(.hidden)

                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.secondary)
                        TextField(mode == 0 ? "搜索菜品" : "搜索档口", text: $search)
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
                    .listRowSeparator(.hidden)

                    modeSwitch
                        .listRowSeparator(.hidden)
                }

                if mode == 1 {
                    Section {
                        arrivalRow
                    }
                }

                Section(header: Text(mode == 0 ? "菜品" : "档口")) {
                    if mode == 0 {
                        if filteredItems.isEmpty { emptyRow }
                        ForEach(filteredItems, id: \.self) { item in
                            NavigationLink(destination: ItemDetailView(item: item, day: day)) {
                                ItemRowView(item: item, day: day)
                            }
                        }
                    } else {
                        if filteredStalls.isEmpty { emptyRow }
                        ForEach(filteredStalls, id: \.self) { stall in
                            HStack(spacing: 10) {
                                // 行内点一下就打标，不用进详情
                                Button {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        store.toggleArrived(stall, day: day)
                                    }
                                } label: {
                                    Image(systemName: store.isArrived(stall, day: day)
                                          ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 22))
                                        .foregroundColor(store.isArrived(stall, day: day)
                                                         ? Theme.jade : Color(.tertiaryLabel))
                                }
                                .buttonStyle(.borderless)

                                NavigationLink(destination: StallDetailView(stall: stall, day: day)) {
                                    StallRowView(stall: stall, day: day)
                                }
                            }
                        }
                    }
                }

                Section {
                } footer: {
                    Text("共 \(dayCount) 条 · 合计 \(fmtQty(store.dayTotal(day))) 斤")
                        .font(.caption)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                // 首次进入：今天没数据就自动跳到最近有数据的那天（含提前导入的明天/后天）
                if !didInitDate {
                    didInitDate = true
                    date = store.date(forDay: store.defaultDay)
                }
            }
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
                    Button { showAdd = true } label: { Label("新增", systemImage: "plus") }
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { showImporter = true } label: { Label("导入表格", systemImage: "square.and.arrow.down") }
                        .disabled(importing)
                }
            }
            .sheet(isPresented: $showAdd) {
                AddNameView(isItem: mode == 0)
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
    }

    // MARK: - 首页组件

    /// 顶部主卡
    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(shortDay(day))
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(.white.opacity(0.8))
                    Text(mode == 0 ? "菜品目录" : "档口到货")
                        .font(.system(size: 25, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                    Text(dayCount > 0
                         ? "\(dayCount) 条记录 · 合计 \(fmtQty(store.dayTotal(day))) 斤"
                         : "还没有录入，用「导入表格」或「+」新增")
                        .font(.footnote)
                        .foregroundColor(.white.opacity(0.85))
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                arrivalRing
            }

            HStack(spacing: 0) {
                heroStat("菜品", "\(store.allItems.count)")
                heroDivider
                heroStat("档口", "\(store.allStalls.count)")
                heroDivider
                heroStat("未到齐", "\(max(expectedStalls.count - markedStallCount, 0))")
            }
        }
        .padding(18)
        .background(Theme.heroGradient)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: Theme.amberDeep.opacity(0.30), radius: 18, x: 0, y: 10)
    }

    /// 右侧到齐环
    private var arrivalRing: some View {
        let total = max(expectedStalls.count, 1)
        let done = markedStallCount
        let ratio = min(max(Double(done) / Double(total), 0.001), 1)
        return ZStack {
            Circle()
                .stroke(Color.white.opacity(0.28), lineWidth: 7)
            Circle()
                .trim(from: 0, to: CGFloat(ratio))
                .stroke(Color.white, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(done)/\(expectedStalls.count)")
                    .font(Theme.num(15))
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
                .font(Theme.num(18))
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
            withAnimation(.easeInOut(duration: 0.2)) { mode = tag }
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
    private var arrivalRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("已到齐 \(markedStallCount)/\(expectedStalls.count) 个档口")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(expectedStalls.isEmpty
                                     ? .secondary
                                     : (markedStallCount == expectedStalls.count ? Theme.jade : Theme.amberDeep))
                Spacer()
                Toggle("只看未到齐", isOn: $onlyUnmarked)
                    .font(.subheadline)
                    .fixedSize()
                    .tint(Theme.amber)
            }
            ProgressView(value: Double(markedStallCount),
                         total: Double(max(expectedStalls.count, 1)))
                .tint(markedStallCount == expectedStalls.count && !expectedStalls.isEmpty
                      ? Theme.jade : Theme.amber)
            if noDataCount > 0 {
                Text("其中 \(noDataCount) 个整条还没录")
                    .font(.caption)
                    .foregroundColor(Theme.ruby)
            }
        }
        .padding(.vertical, 2)
    }

    private var emptyRow: some View {
        VStack(spacing: 10) {
            Image(systemName: "tray")
                .font(.system(size: 30, weight: .light))
                .foregroundColor(Theme.amber.opacity(0.75))
            Text(mode == 0 ? "这天还没有菜品数据" : "这天还没有档口数据")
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
                        .font(Theme.num(24))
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
                        .font(Theme.num(24))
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
                    .font(Theme.num(17, weight: .semibold))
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

/// 首字色块：像一线 App 的分类头像
struct Glyph: View {
    var char: String
    var tint: Color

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
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

/// 目录行：菜品
struct ItemRowView: View {
    @EnvironmentObject var store: SortingStore
    let item: String
    let day: String

    private var stalls: Set<String> {
        Set(store.cells(on: day).filter { $0.item == item }.map { $0.stall })
    }
    private var arrived: Int { stalls.filter { store.isArrived($0, day: day) }.count }
    private var total: Double { store.itemTotal(item, day: day) }

    var body: some View {
        HStack(spacing: 12) {
            Glyph(char: item, tint: Theme.jade)
            VStack(alignment: .leading, spacing: 3) {
                Text(item)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                Text(stalls.isEmpty ? "没有档口要这货" : "\(stalls.count) 个档口 · 已到 \(arrived)")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 6)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(total > 0 ? fmtQty(total) : "—")
                    .font(Theme.num(20, weight: .semibold))
                    .foregroundColor(total > 0 ? Theme.amberDeep : Color(.tertiaryLabel))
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
    @EnvironmentObject var store: SortingStore
    let stall: String
    let day: String

    private var cells: [Cell] { store.cells(on: day).filter { $0.stall == stall } }
    private var kinds: Int { Set(cells.map { $0.item }).count }
    private var total: Double { store.stallTotal(stall, day: day) }
    private var arrived: Bool { store.isArrived(stall, day: day) }
    private var noData: Bool { store.arrivalReport(day: day).noData.contains(stall) }

    var body: some View {
        HStack(spacing: 12) {
            Glyph(char: stall, tint: Theme.amber)
            VStack(alignment: .leading, spacing: 4) {
                Text(stall)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if noData {
                        tag("整条没录", Theme.ruby)
                    } else if cells.isEmpty {
                        tag("没有货", .secondary)
                    } else {
                        Text("\(kinds) 种")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        if arrived { tag("已到齐", Theme.jade) }
                    }
                }
            }
            Spacer(minLength: 6)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(total > 0 ? fmtQty(total) : "—")
                    .font(Theme.num(20, weight: .semibold))
                    .foregroundColor(total > 0 ? Theme.amberDeep : Color(.tertiaryLabel))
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
