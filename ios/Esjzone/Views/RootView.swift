import SwiftUI

struct RootView: View {
    @Environment(AppStore.self) private var store
    @State private var showSplash = true

    var body: some View {
        ZStack {
            if store.isAuthenticated || store.guestMode {
                MainTabView()
                    .transition(.opacity)
            } else {
                LoginView()
                    .transition(.opacity)
            }
            if showSplash {
                SplashView()
                    .transition(.opacity)
                    .zIndex(2)
            }
            ToastOverlay()
                .zIndex(3)
        }
        .animation(.easeInOut(duration: 0.35), value: store.isAuthenticated)
        .animation(.easeInOut(duration: 0.35), value: store.guestMode)
        .task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            withAnimation(.easeOut(duration: 0.35)) {
                showSplash = false
            }
        }
    }
}

struct SplashView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            LinearGradient(
                colors: [store.palette.accent.opacity(0.22), store.palette.accentSoft.opacity(0.10), .clear],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
            VStack(spacing: 18) {
                ZStack {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(store.palette.accent.opacity(0.16))
                        .frame(width: 104, height: 104)
                    Image(systemName: "text.book.closed.fill")
                        .font(.system(size: 46, weight: .semibold))
                        .foregroundStyle(store.palette.accent)
                }
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                Text("Esjzone")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                Text("ESJ Zone 原生阅读体验")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
