import SwiftUI
import WebKit
import SafariServices

struct SafariView: UIViewControllerRepresentable {
    let urlString: String

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let url = URL(string: urlString) ?? URL(string: "https://www.esjzone.cc/")!
        let controller = SFSafariViewController(url: url)
        controller.preferredControlTintColor = UIColor(named: "AccentColor")
        return controller
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}

struct WebVerifyView: UIViewRepresentable {
    let url: URL
    let onFinish: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onFinish: (String) -> Void
        private var finished = false

        init(onFinish: @escaping (String) -> Void) {
            self.onFinish = onFinish
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !finished else { return }
            let script = "document.documentElement.outerHTML"
            webView.evaluateJavaScript(script) { [weak self] value, _ in
                guard let self = self, !self.finished, let html = value as? String else { return }
                let lower = html.lowercased()
                let isChallenge = lower.contains("just a moment") || lower.contains("challenge-platform") || lower.contains("cf-chl-")
                let hasContent = lower.contains("id=\"content\"") || lower.contains("class=\"forum-content") || lower.contains("id=\"integration\"")
                if !isChallenge && hasContent && html.count > 200 {
                    self.finished = true
                    DispatchQueue.main.async {
                        self.onFinish(html)
                    }
                }
            }
        }
    }
}

struct AuthenticatedWebView: UIViewRepresentable {
    let urlString: String

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.allowsBackForwardNavigationGestures = true
        guard let url = URL(string: urlString) else { return webView }
        let host = url.host ?? ""
        let cookies = SessionStore.shared.session(for: host)?.cookies ?? [:]
        if cookies.isEmpty {
            webView.load(URLRequest(url: url))
            return webView
        }
        let cookieStore = configuration.websiteDataStore.httpCookieStore
        let group = DispatchGroup()
        let expires = Date().addingTimeInterval(30 * 24 * 60 * 60)
        for (name, value) in cookies {
            var props: [HTTPCookiePropertyKey: Any] = [
                .domain: host,
                .path: "/",
                .name: name,
                .value: value,
                .version: "0",
                .expires: expires
            ]
            if url.scheme?.lowercased() == "https" {
                props[.secure] = "TRUE"
            }
            if let cookie = HTTPCookie(properties: props) {
                group.enter()
                cookieStore.setCookie(cookie) { group.leave() }
            }
        }
        group.notify(queue: .main) {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct ProfileEditWebView: View {
    let urlString: String

    var body: some View {
        AuthenticatedWebView(urlString: urlString)
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("个人信息")
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct WebVerifySheet: View {
    let url: URL
    let onFinish: (String) -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            WebVerifyView(url: url) { html in
                onFinish(html)
            }
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("完成人机验证")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消", action: onCancel)
                }
            }
        }
    }
}
