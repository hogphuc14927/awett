// SPDX-License-Identifier: GPL-3.0-only
// Tạo WKWebView dùng chung phiên đăng nhập TikTok (cho Tin nhắn, Đăng nhập, Xác minh).
import Foundation
import WebKit

@MainActor
public enum TikTokWeb {
    public static var messagesURL: URL { URL(string: "https://www.tiktok.com/messages")! }
    public static var loginURL: URL { URL(string: "https://www.tiktok.com/login")! }
    public static var homeURL: URL { URL(string: "https://www.tiktok.com/")! }

    public static func messageURL(userID: String?) -> URL {
        guard let userID, !userID.isEmpty,
              let url = URL(string: "https://www.tiktok.com/messages?u=\(userID)") else { return messagesURL }
        return url
    }

    /// Tạo WKWebView chia sẻ WKWebsiteDataStore.default().
    /// - desktop: dùng bản máy tính (cần cho trang Tin nhắn đầy đủ của TikTok).
    public static func makeWebView(url: URL, desktop: Bool = true) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.allowsInlineMediaPlayback = true
        cfg.defaultWebpagePreferences.preferredContentMode = desktop ? .desktop : .mobile
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.customUserAgent = desktop ? TTConfig.desktopUA : TTConfig.mobileUA
        w.allowsBackForwardNavigationGestures = true
        w.load(URLRequest(url: url))
        return w
    }
}
