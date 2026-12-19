import SwiftUI

struct MainTabView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        TabView(selection: $store.selectedTab) {
            Tab(value: AppTab.home) {
                HomeView()
            } label: {
                Label(store.convert("主页"), systemImage: "house.fill")
            }
            Tab(value: AppTab.history) {
                HistoryView()
            } label: {
                Label(store.convert("历史"), systemImage: "clock.arrow.circlepath")
            }
            Tab(value: AppTab.bookshelf) {
                BookshelfView()
            } label: {
                Label(store.convert("书架"), systemImage: "books.vertical.fill")
            }
            Tab(value: AppTab.profile) {
                ProfileView()
            } label: {
                Label(store.convert("我的"), systemImage: "person.crop.circle.fill")
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .task {
            await store.syncTagIndexes(force: false)
        }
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
        case .searchTag(let keyword):
            SearchView(initialKeyword: keyword)
        case .settings:
            SettingsView()
        case .diagnostics:
            DiagnosticsView()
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
        case .profileEditor:
            ProfileEditView()
        case .userProfile(let uid, let name):
            UserProfileView(uid: uid, name: name)
        case .forumBoard(let url, let title):
            ForumBoardView(url: url, title: title)
        case .forumThread(let url, let title):
            ForumThreadView(url: url, title: title)
        case .accountList(let kind):
            AccountListView(kind: kind)
        case .messageThread(let chatDataId, let title, let targetName, let targetUid):
            MessageThreadView(chatDataId: chatDataId, title: title, targetName: targetName, targetUid: targetUid)
        case .tagFilter:
            TagFilterView()
        case .web(let url):
            SafariView(urlString: url)
        case .licenses:
            LicensesView()
        }
    }
}
