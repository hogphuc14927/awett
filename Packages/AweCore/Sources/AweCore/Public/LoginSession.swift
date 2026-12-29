// SPDX-License-Identifier: GPL-3.0-only
import Combine
import UIKit
import WebKit

/// Phiên đăng nhập TikTok: mở trang đăng nhập chính thức của TikTok trong WKWebView
/// (hỗ trợ QR, SĐT/Email, Google, Apple, Facebook và xác minh captcha) rồi tự động nhận diện cookie `sessionid`.
@MainActor
public final class LoginSession: NSObject, ObservableObject, WKNavigationDelegate {
    @Published public private(set) var isSignedIn = false
    @Published public private(set) var isLoading = true
    public let webView: WKWebView
    private var pollTask: Task<Void, Never>?

    public override init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.allowsInlineMediaPlayback = true
        cfg.defaultWebpagePreferences.preferredContentMode = .mobile
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.customUserAgent = TTConfig.mobileUA
        self.webView = w
        super.init()
        w.navigationDelegate = self
        w.load(URLRequest(url: TikTokWeb.loginURL))
        startPolling()
    }

    deinit {
        pollTask?.cancel()
    }

    public func restart() {
        isSignedIn = false
        isLoading = true
        webView.load(URLRequest(url: TikTokWeb.loginURL))
        startPolling()
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !self.isSignedIn else { return }
                if await TTSession.shared.loggedIn() {
                    self.isSignedIn = true
                    NotificationCenter.default.post(name: .aweSessionChanged, object: nil)
                    return
                }
            }
        }
    }

    public func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        Task { @MainActor [weak self] in
            guard let self, !self.isSignedIn else { return }
            if await TTSession.shared.loggedIn() {
                self.isSignedIn = true
                NotificationCenter.default.post(name: .aweSessionChanged, object: nil)
            }
        }
    }

    public func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        let s = action.request.url?.scheme?.lowercased() ?? ""
        decisionHandler(["http", "https", "about", "blob", "data"].contains(s) ? .allow : .cancel)
    }
}
