import SwiftUI

@main
struct CargoSortingApp: App {
    @StateObject private var store = SortingStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .tint(.orange)
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            EntryView()
                .tabItem { Label("目录", systemImage: "list.bullet") }
            QueryView()
                .tabItem { Label("查询", systemImage: "magnifyingglass") }
            StatsView()
                .tabItem { Label("统计", systemImage: "chart.bar.fill") }
            AnalysisView()
                .tabItem { Label("分析", systemImage: "chart.line.uptrend.xyaxis") }
        }
    }
}