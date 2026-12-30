import SwiftUI

/// 原生 SwiftUI TabView 主导航框架
/// 严格遵循 Apple 官方《Adopting Liquid Glass》文档：使用系统原生 TabView 与 NavigationStack，
/// 不覆盖自定义不透明底栏，自动获得系统级 Liquid Glass 悬浮胶囊底栏、滚动收起与完整无障碍/动态字体支持。
struct MainTabView: View {
    enum Tab: Int, Hashable {
        case bookshelf = 0
        case discover = 1
        case sources = 2
        case settings = 3
    }

    @State private var selectedTab: Tab = .bookshelf

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                BookshelfView()
            }
            .tabItem {
                Label("书架", systemImage: "books.vertical")
            }
            .tag(Tab.bookshelf)

            NavigationStack {
                DiscoverView()
            }
            .tabItem {
                Label("发现", systemImage: "safari")
            }
            .tag(Tab.discover)

            NavigationStack {
                BookSourceListView()
            }
            .tabItem {
                Label("书源", systemImage: "globe.asia.australia")
            }
            .tag(Tab.sources)

            NavigationStack {
                SettingsView()
            }
            .tabItem {
                Label("我的", systemImage: "person.crop.circle")
            }
            .tag(Tab.settings)
        }
        .tint(Color.accentColor)
    }
}
