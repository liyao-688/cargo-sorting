import SwiftUI

/// 统计：按日汇总总斤数、各档口斤数排行、各菜品斤数排行
struct StatsView: View {
    @EnvironmentObject var store: SortingStore
    @State private var date = Date()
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
                    DatePicker("日期", selection: $date, in: ...Date(), displayedComponents: .date)
                        .datePickerStyle(.compact)
                }
                Section(header: Text("当日汇总")) {
                    summaryRow(title: "总斤数", value: fmtQty(store.dayTotal(day)) + " 斤")
                    summaryRow(title: "有货菜品", value: "\(itemRank.count) 种")
                    summaryRow(title: "有货档口", value: "\(stallRank.count) 个")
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
                .font(.headline)
                .foregroundColor(.orange)
        }
    }
}