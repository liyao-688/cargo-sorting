import SwiftUI

/// 每日录入：按菜品或按档口填写数量（斤）与备注，支持复制昨日、新增菜品/档口
struct EntryView: View {
    @EnvironmentObject var store: SortingStore
    @State private var date = Date()
    @State private var mode = 0
    @State private var search = ""
    @State private var showAdd = false
    @State private var copiedMsg = false
    @State private var noPrevMsg = false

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
                    Button { showAdd = true } label: { Image(systemName: "plus") }
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { copyYesterday() } label: { Image(systemName: "doc.on.doc") }
                }
            }
            .sheet(isPresented: $showAdd) {
                AddNameView(isItem: mode == 0)
            }
            .alert("已复制最近一天的数据", isPresented: $copiedMsg) {
                Button("好", role: .cancel) {}
            }
            .alert("没有更早的数据可复制", isPresented: $noPrevMsg) {
                Button("好", role: .cancel) {}
            }
        }
        .navigationViewStyle(.stack)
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