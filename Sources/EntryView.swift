import SwiftUI
import UniformTypeIdentifiers

/// 每日录入：按菜品或按档口填写数量（斤）与备注，支持复制昨日、新增菜品/档口、导入文档与粘贴表格文字
struct EntryView: View {
    @EnvironmentObject var store: SortingStore
    @State private var date = Date()
    @State private var mode = 0
    @State private var search = ""
    @State private var showAdd = false
    @State private var copiedMsg = false
    @State private var noPrevMsg = false
    @State private var showImporter = false
    @State private var showPaste = false
    @State private var pending: SortingStore.ImportPayload? = nil
    @State private var showConfirm = false
    @State private var importMsg: String? = nil
    @State private var importing = false

    private var day: String { SortingStore.dayKey(of: date) }

    private var filteredItems: [String] {
        store.allItems.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
    }
    private var filteredStalls: [String] {
        store.allStalls.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                DatePicker("日期", selection: $date, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                Picker("", selection: $mode) {
                    Text("按菜品").tag(0)
                    Text("按档口").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.bottom, 6)

                Button {
                    showPaste = true
                } label: {
                    Label("粘贴表格文字录入", systemImage: "clipboard.fill")
                        .font(.subheadline)
                }
                .padding(.bottom, 6)

                List {
                    if mode == 0 {
                        ForEach(filteredItems, id: \.self) { item in
                            NavigationLink(destination: ItemDetailView(item: item, day: day)) {
                                HStack {
                                    Text(item)
                                    Spacer()
                                    let t = store.itemTotal(item, day: day)
                                    if t > 0 {
                                        Text(fmtQty(t) + "斤")
                                            .font(.subheadline)
                                            .foregroundColor(.orange)
                                    }
                                }
                            }
                        }
                    } else {
                        ForEach(filteredStalls, id: \.self) { stall in
                            NavigationLink(destination: StallDetailView(stall: stall, day: day)) {
                                HStack {
                                    Text(stall)
                                    Spacer()
                                    let t = store.stallTotal(stall, day: day)
                                    if t > 0 {
                                        Text(fmtQty(t) + "斤")
                                            .font(.subheadline)
                                            .foregroundColor(.orange)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("每日录入")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: mode == 0 ? "搜索菜品" : "搜索档口")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showAdd = true } label: { Label("新增", systemImage: "plus") }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showImporter = true } label: { Label("导入", systemImage: "square.and.arrow.down") }
                        .disabled(importing)
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { copyYesterday() } label: { Label("复制昨日", systemImage: "doc.on.doc") }
                }
            }
            .sheet(isPresented: $showAdd) {
                AddNameView(isItem: mode == 0)
            }
            .sheet(isPresented: $showPaste) {
                PasteImportView { text in
                    handleText(text)
                }
            }
            .sheet(isPresented: $showConfirm) {
                if let payload = pending {
                    ImportConfirmView(payload: payload) {
                        confirmImport()
                    }
                }
            }
            .alert("已复制最近一天的数据", isPresented: $copiedMsg) {
                Button("好", role: .cancel) {}
            }
            .alert("没有更早的数据可复制", isPresented: $noPrevMsg) {
                Button("好", role: .cancel) {}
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

    private func handleText(_ text: String) {
        let matrix = TableParser.matrix(from: text)
        guard let payload = TableParser.parse(matrix: matrix,
                                              stallNames: store.allStalls,
                                              fallbackDate: day) else {
            importMsg = "没有识别到有效表格内容，请确认每行菜品在最前、后面是各档口数量。"
            return
        }
        pending = payload
        showConfirm = true
    }

    private func confirmImport() {
        guard let payload = pending else { return }
        let n = store.importDay(payload)
        if let d = SortingStore.date(fromKey: payload.date) { date = d }
        pending = nil
        importMsg = "导入成功：\(payload.date)，共 \(n) 条，已切换到该日期。"
    }

    private func copyYesterday() {
        if let prev = store.previousDay(before: day) {
            store.copyDay(from: prev, to: day)
            copiedMsg = true
        } else {
            noPrevMsg = true
        }
    }
}

private enum ImportError: Error { case decode }

/// 粘贴表格文字录入
struct PasteImportView: View {
    @Environment(\.dismiss) private var dismiss
    let onSubmit: (String) -> Void
    @State private var text = ""

    var body: some View {
        NavigationView {
            Form {
                Text("把表格里的内容粘贴到下方（每行一条，菜品在最前，后面是各档口数量）；也可直接粘贴 CSV 文本。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                TextEditor(text: $text)
                    .frame(minHeight: 220)
            }
            .navigationTitle("粘贴表格文字")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("下一步") {
                        onSubmit(text)
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

/// 导入预览确认
struct ImportConfirmView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: SortingStore
    let payload: SortingStore.ImportPayload
    let onConfirm: () -> Void

    private var itemCount: Int { Set(payload.cells.map { $0.item }).count }
    private var stallCount: Int { Set(payload.cells.map { $0.stall }).count }
    private var totalQty: Double { payload.cells.reduce(0) { $0 + $1.qty } }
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
        HStack { Text(k); Spacer(); Text(v).foregroundColor(.orange) }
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
                    Text("合计")
                    Spacer()
                    Text(fmtQty(store.itemTotal(item, day: day)) + "斤")
                        .font(.headline)
                        .foregroundColor(.orange)
                }
            }
            Section(header: Text("各档口数量（斤），不填即为 0")) {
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
                    Text("合计")
                    Spacer()
                    Text(fmtQty(store.stallTotal(stall, day: day)) + "斤")
                        .font(.headline)
                        .foregroundColor(.orange)
                }
            }
            Section(header: Text("各菜品数量（斤），不填即为 0")) {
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

/// 单行录入：名称 + 数量 + 备注
struct CellRow: View {
    @EnvironmentObject var store: SortingStore
    let label: String
    let item: String
    let stall: String
    let day: String

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.subheadline)
                .frame(width: 96, alignment: .leading)
            TextField("0", value: qtyBinding, format: .number)
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
                .frame(width: 72)
            TextField("备注", text: noteBinding)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
        }
        .padding(.vertical, 2)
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
