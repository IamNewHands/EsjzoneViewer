import SwiftUI

struct MainTabView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        TabView(selection: $store.selectedTab) {
            Tab("主页", systemImage: "house.fill", value: AppTab.home) {
                HomeView()
            }
            Tab("历史", systemImage: "clock.arrow.circlepath", value: AppTab.history) {
                HistoryView()
            }
            Tab("书架", systemImage: "books.vertical.fill", value: AppTab.bookshelf) {
                BookshelfView()
            }
            Tab("我的", systemImage: "person.crop.circle.fill", value: AppTab.profile) {
                ProfileView()
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
    }
}

struct RouteDestinationView: View {
    let route: AppRoute

    var body: some View {
        switch route {
        case .novel(let url, let name):
            NovelDetailView(url: url, name: name)
        case .reader(let readerRoute):
            ReaderView(route: readerRoute)
        case .list(let category, let sort, let title):
            NovelListView(category: category, sort: sort, title: title)
        case .search:
            SearchView()
        case .settings:
            SettingsView()
        case .downloads:
            DownloadsView()
        case .bookmarks:
            BookmarksView()
        case .stats:
            ReadingStatsView()
        case .comments(let pageUrl, let title):
            CommentsView(pageURL: pageUrl, title: title)
        case .systemMessages:
            SystemMessagesView()
        case .profileEdit(let url):
            ProfileEditWebView(urlString: url)
        case .web(let url):
            SafariView(urlString: url)
        case .licenses:
            LicensesView()
        }
    }
}
