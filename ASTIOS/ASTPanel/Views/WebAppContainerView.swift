import SwiftUI
import WebKit

@MainActor
private final class WebAppController: ObservableObject {
    @Published var isLoading = true
    @Published var progress = 0.0
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var loadError: String?

    weak var webView: WKWebView?

    func reload() {
        loadError = nil
        webView?.reload()
    }

    func goBack() {
        webView?.goBack()
    }

    func goForward() {
        webView?.goForward()
    }

    func updateNavigationState(for webView: WKWebView) {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        isLoading = webView.isLoading
        progress = webView.estimatedProgress
    }
}

struct WebAppContainerView: View {
    @StateObject private var controller = WebAppController()

    var body: some View {
        VStack(spacing: 0) {
            WebAppWebView(controller: controller)
                .overlay(alignment: .top) {
                    if controller.isLoading {
                        ProgressView(value: controller.progress)
                            .tint(Color(red: 0.04, green: 0.55, blue: 0.48))
                            .progressViewStyle(.linear)
                    }
                }
                .overlay {
                    if let loadError = controller.loadError {
                        ContentUnavailableView {
                            Label("Connessione non riuscita", systemImage: "wifi.exclamationmark")
                        } description: {
                            Text(loadError)
                        } actions: {
                            Button("Riprova") { controller.reload() }
                                .buttonStyle(.borderedProminent)
                        }
                        .padding()
                        .background(.regularMaterial)
                    }
                }

            HStack(spacing: 26) {
                Button { controller.goBack() } label: {
                    Image(systemName: "chevron.backward")
                }
                .disabled(!controller.canGoBack)
                .accessibilityLabel("Indietro")

                Button { controller.goForward() } label: {
                    Image(systemName: "chevron.forward")
                }
                .disabled(!controller.canGoForward)
                .accessibilityLabel("Avanti")

                Spacer()

                Text("AST Panel")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Button { controller.reload() } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("Ricarica pagina")
            }
            .buttonStyle(.plain)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Color(red: 0.08, green: 0.25, blue: 0.39))
            .padding(.horizontal, 22)
            .frame(height: 48)
            .background(.bar)
            .overlay(alignment: .top) {
                Color.black.opacity(0.08).frame(height: 0.5)
            }
        }
        .background(.white)
    }
}

private struct WebAppWebView: UIViewRepresentable {
    @ObservedObject var controller: WebAppController

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        controller.webView = webView
        controller.updateNavigationState(for: webView)

        var request = URLRequest(url: Self.initialURL)
        request.cachePolicy = .useProtocolCachePolicy
        request.timeoutInterval = 45
        webView.load(request)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    private static var initialURL: URL {
        SupabaseConfiguration.webBaseURL.appending(path: "admin-functional.html")
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let controller: WebAppController

        init(controller: WebAppController) {
            self.controller = controller
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            controller.loadError = nil
            controller.isLoading = true
            controller.progress = webView.estimatedProgress
            controller.updateNavigationState(for: webView)
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            controller.loadError = nil
            controller.updateNavigationState(for: webView)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            controller.loadError = nil
            controller.updateNavigationState(for: webView)
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            report(error, from: webView)
        }

        func webView(
            _ webView: WKWebView,
            didFail navigation: WKNavigation!,
            withError error: Error
        ) {
            report(error, from: webView)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }

            if ["mailto", "tel", "sms"].contains(url.scheme?.lowercased() ?? "") {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }

            decisionHandler(.allow)
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            guard navigationAction.targetFrame == nil else { return nil }
            webView.load(navigationAction.request)
            return nil
        }

        private func report(_ error: Error, from webView: WKWebView) {
            let nsError = error as NSError
            guard nsError.code != NSURLErrorCancelled else {
                controller.updateNavigationState(for: webView)
                return
            }
            controller.isLoading = false
            controller.progress = 0
            controller.loadError = error.localizedDescription
            controller.updateNavigationState(for: webView)
        }
    }
}
