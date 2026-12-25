import SwiftUI

/// 统计：按日汇总总斤数、各档口斤数排行、各菜品斤数排行
struct StatsView: View {
    @EnvironmentObject var store: SortingStore
    @State private var date = Date()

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
            }
            .navigationTitle("统计")
            .navigationBarTitleDisplayMode(.inline)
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