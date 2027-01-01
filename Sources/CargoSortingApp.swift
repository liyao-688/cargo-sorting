import SwiftUI
import UIKit

@main
struct CargoSortingApp: App {
    @StateObject private var store = SortingStore()

    init() {
        // 导航栏、标签栏用浅色玻璃质感，深色模式也能自己适配
        let nav = UINavigationBarAppearance()
        nav.configureWithDefaultBackground()
        nav.shadowColor = .clear
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav

        let tab = UITabBarAppearance()
        tab.configureWithDefaultBackground()
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .tint(Theme.amber)
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            EntryView()
                .tabItem { Label("目录", systemImage: "square.grid.2x2.fill") }
            QueryView()
                .tabItem { Label("查询", systemImage: "magnifyingglass") }
            StatsView()
                .tabItem { Label("统计", systemImage: "chart.bar.xaxis") }
            AnalysisView()
                .tabItem { Label("分析", systemImage: "chart.xyaxis.line") }
        }
    }
}
