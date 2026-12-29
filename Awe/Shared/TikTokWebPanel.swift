// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI
import WebKit

/// Khung hiển thị TikTok Web nền tối, đã dọn gọn thanh menu thừa và dùng chung phiên đăng nhập.
struct TikTokWebPanel: View {
    let url: URL
    var desktop = true
    var hideSidebar = true
    var focusComments = false
    var reloadToken = 0
    @State private var isLoading = true
    @State private var webView: WKWebView?

    var body: some View {
        ZStack(alignment: .top) {
            Color.page.ignoresSafeArea()
            CleanWebHost(
                url: url,
                desktop: desktop,
                hideSidebar: hideSidebar,
                focusComments: focusComments,
                isLoading: $isLoading,
                webView: $webView
            )
            if isLoading {
                ProgressView()
                    .tint(.white)
                    .padding(12)
                    .glassEffect(.regular, in: .circle)
                    .padding(.top, 28)
            }
        }
        .onChange(of: url) { _, newURL in
            guard let webView, webView.url != newURL else { return }
            isLoading = true
            webView.load(URLRequest(url: newURL))
        }
        .onChange(of: reloadToken) { _, _ in
            guard let webView else { return }
            isLoading = true
            webView.reload()
        }
    }
}

private struct CleanWebHost: UIViewRepresentable {
    let url: URL
    let desktop: Bool
    let hideSidebar: Bool
    let focusComments: Bool
    @Binding var isLoading: Bool
    @Binding var webView: WKWebView?

    func makeCoordinator() -> Coordinator { Coordinator(isLoading: $isLoading) }

    func makeUIView(context: Context) -> WKWebView {
        let w = TikTokWeb.makeCleanWebView(
            url: url,
            desktop: desktop,
            hideSidebar: hideSidebar,
            focusComments: focusComments
        )
        w.navigationDelegate = context.coordinator
        w.uiDelegate = context.coordinator
        DispatchQueue.main.async { webView = w }
        return w
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        @Binding var isLoading: Bool
        init(isLoading: Binding<Bool>) { _isLoading = isLoading }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isLoading = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            isLoading = false
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
            }
            return nil
        }
    }
}
