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

        // 列表自身的底透明，才能露出「设置」里选的页面底色（iOS 15 没有 scrollContentBackground）
        UITableView.appearance().backgroundColor = .clear
        UITableViewCell.appearance().backgroundColor = .clear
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
    @EnvironmentObject var store: SortingStore
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var settings = AppSettings.shared
    /// 页面切换放这里：换主题时 TabView 的整体结构不变，聊天记录和输入都不会丢
    @State private var tab = 0
    @State private var inited = false

    var body: some View {
        TabView(selection: $tab) {
            EntryView()
                .tabItem { Label("目录", systemImage: "square.grid.2x2.fill") }
                .tag(0)
            QueryView()
                .tabItem { Label("查询", systemImage: "magnifyingglass") }
                .tag(1)
            StatsView()
                .tabItem { Label("统计", systemImage: "chart.bar.xaxis") }
                .tag(2)
            AnalysisView()
                .tabItem { Label("分析", systemImage: "chart.xyaxis.line") }
                .tag(3)
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape.fill") }
                .tag(4)
        }
        .tint(Theme.accent)
        .background(Theme.pageBackground.ignoresSafeArea())
        .preferredColorScheme(settings.scheme)
        .onAppear {
            guard !inited else { return }
            inited = true
            // 用户设过「默认打开哪页」就跳过去
            if (0...4).contains(settings.launchTab) { tab = settings.launchTab }
        }
        // 写盘是防抖的，回到后台一定要强制落盘，避免被系统回收时丢最后几条
        .onChange(of: scenePhase) { phase in
            if phase != .active { store.flush() }
        }
    }
}
