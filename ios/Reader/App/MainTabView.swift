import SwiftUI

/// iOS 26/27 Liquid Glass 悬浮胶囊底栏主框架（对齐安卓开源阅读 4 大主标签）
struct MainTabView: View {
    enum Tab: Int, CaseIterable, Identifiable {
        case bookshelf = 0
        case discover = 1
        case sources = 2
        case settings = 3

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .bookshelf: return "书架"
            case .discover: return "发现"
            case .sources: return "书源"
            case .settings: return "我的"
            }
        }

        var icon: String {
            switch self {
            case .bookshelf: return "books.vertical"
            case .discover: return "safari"
            case .sources: return "globe.asia.australia"
            case .settings: return "person.crop.circle"
            }
        }

        var selectedIcon: String {
            switch self {
            case .bookshelf: return "books.vertical.fill"
            case .discover: return "safari.fill"
            case .sources: return "globe.asia.australia.fill"
            case .settings: return "person.crop.circle.fill"
            }
        }
    }

    @State private var selectedTab: Tab = .bookshelf
    @Namespace private var tabAnimation

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch selectedTab {
                case .bookshelf:
                    NavigationStack { BookshelfView() }
                case .discover:
                    NavigationStack { DiscoverView() }
                case .sources:
                    NavigationStack { BookSourceListView() }
                case .settings:
                    NavigationStack { SettingsView() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom) {
                Color.clear.frame(height: 76)
            }

            floatingGlassTabBar
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    private var floatingGlassTabBar: some View {
        HStack(spacing: 4) {
            ForEach(Tab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: isSelected ? tab.selectedIcon : tab.icon)
                            .font(.system(size: 19, weight: isSelected ? .semibold : .regular))
                            .symbolEffect(.bounce, value: isSelected)
                        Text(tab.title)
                            .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background {
                        if isSelected {
                            Capsule(style: .continuous)
                                .fill(Color.accentColor.opacity(0.15))
                                .overlay {
                                    Capsule(style: .continuous)
                                        .strokeBorder(Color.accentColor.opacity(0.32), lineWidth: 0.8)
                                }
                                .matchedGeometryEffect(id: "activeTabPill", in: tabAnimation)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background {
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.65), .white.opacity(0.15), .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                }
                .shadow(color: .black.opacity(0.14), radius: 20, x: 0, y: 8)
        }
    }
}
