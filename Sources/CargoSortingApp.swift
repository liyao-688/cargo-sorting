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
                .tabItem { Label("录入", systemImage: "square.and.pencil") }
            QueryView()
                .tabItem { Label("语音查询", systemImage: "mic.fill") }
            StatsView()
                .tabItem { Label("统计", systemImage: "chart.bar.fill") }
            AnalysisView()
                .tabItem { Label("分析", systemImage: "chart.line.uptrend.xyaxis") }
        }
    }
}