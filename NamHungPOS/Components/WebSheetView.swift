import SwiftUI
import WebKit

struct WebRouteDestination: Identifiable {
    let id = UUID()
    let title: String
    let path: String
}

struct WebSheetView: View {
    let destination: WebRouteDestination
    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = true
    @State private var reloadTrigger = UUID()

    private var targetURL: URL? {
        let base = APIClient.shared.baseURL
        if destination.path.hasPrefix("http://") || destination.path.hasPrefix("https://") {
            return URL(string: destination.path)
        }
        if destination.path.hasPrefix("#") {
            return URL(string: "\(base)/mobile/\(destination.path)")
        }
        let clean = destination.path.hasPrefix("/") ? destination.path : "/\(destination.path)"
        return URL(string: "\(base)\(clean)")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                if let url = targetURL {
                    NHWebView(url: url, reloadId: reloadTrigger, isLoading: $isLoading)
                        .ignoresSafeArea(edges: .bottom)
                } else {
                    Text("URL không hợp lệ")
                        .foregroundColor(.secondary)
                }
                if isLoading {
                    ProgressView("Đang tải...")
                        .padding(16)
                        .background(.ultraThinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            .navigationTitle(destination.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        reloadTrigger = UUID()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
    }
}

private struct NHWebView: UIViewRepresentable {
    let url: URL
    let reloadId: UUID
    @Binding var isLoading: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(isLoading: $isLoading)
    }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        let web = WKWebView(frame: .zero, configuration: cfg)
        web.navigationDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = true
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.lastReloadId != reloadId {
            context.coordinator.lastReloadId = reloadId
            uiView.reload()
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding var isLoading: Bool
        var lastReloadId: UUID?

        init(isLoading: Binding<Bool>) {
            _isLoading = isLoading
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isLoading = false
        }

        func webView(
            _ webView: WKWebView,
            didReceive challenge: URLAuthenticationChallenge,
            completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
        ) {
            let host = challenge.protectionSpace.host
            if APIClient.isPrivateOrLocalHost(host),
               challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
               let trust = challenge.protectionSpace.serverTrust {
                completionHandler(.useCredential, URLCredential(trust: trust))
                return
            }
            completionHandler(.performDefaultHandling, nil)
        }
    }
}
