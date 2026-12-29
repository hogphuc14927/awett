// SPDX-License-Identifier: GPL-3.0-only
// Tạo WKWebView dùng chung phiên đăng nhập TikTok (cho Tin nhắn, Đăng nhập, Xác minh,
// và các mục API web bị giới hạn như Hồ sơ, Đang follow, LIVE, Bình luận).
import Foundation
import UIKit
import WebKit

@MainActor
public enum TikTokWeb {
    public static var messagesURL: URL { URL(string: "https://www.tiktok.com/messages")! }
    public static var loginURL: URL { URL(string: "https://www.tiktok.com/login")! }
    public static var homeURL: URL { URL(string: "https://www.tiktok.com/")! }
    public static var followingURL: URL { URL(string: "https://www.tiktok.com/following")! }
    public static var liveURL: URL { URL(string: "https://www.tiktok.com/live")! }

    public static var profileURL: URL {
        if let u = TTBridge.shared.selfUniqueId, !u.isEmpty,
           let url = URL(string: "https://www.tiktok.com/@\(u)") {
            return url
        }
        return URL(string: "https://www.tiktok.com/profile")!
    }

    public static func authorURL(name: String) -> URL {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           !encoded.isEmpty,
           let url = URL(string: "https://www.tiktok.com/search/user?q=\(encoded)") {
            return url
        }
        return homeURL
    }

    public static func messageURL(userID: String?) -> URL {
        guard let userID, !userID.isEmpty,
              let url = URL(string: "https://www.tiktok.com/messages?u=\(userID)") else { return messagesURL }
        return url
    }

    /// Tạo WKWebView chia sẻ WKWebsiteDataStore.default().
    /// - desktop: dùng bản máy tính (cần cho trang Tin nhắn / Hồ sơ / LIVE đầy đủ của TikTok).
    public static func makeWebView(url: URL, desktop: Bool = true) -> WKWebView {
        makeCleanWebView(url: url, desktop: desktop, hideSidebar: false, focusComments: false)
    }

    /// Tạo WKWebView có dọn gọn giao diện tối (ẩn banner tải app / menu thừa) để đồng bộ với Awe.
    public static func makeCleanWebView(url: URL, desktop: Bool = true, hideSidebar: Bool = true, focusComments: Bool = false) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.allowsInlineMediaPlayback = true
        cfg.defaultWebpagePreferences.preferredContentMode = desktop ? .desktop : .mobile
        cfg.userContentController.addUserScript(WKUserScript(
            source: cleanChromeJS(hideSidebar: hideSidebar, focusComments: focusComments),
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.customUserAgent = desktop ? TTConfig.desktopUA : TTConfig.mobileUA
        w.allowsBackForwardNavigationGestures = true
        w.isOpaque = false
        w.backgroundColor = .clear
        w.scrollView.backgroundColor = .clear
        w.load(URLRequest(url: url))
        return w
    }

    /// CSS/JS nhẹ chỉ để làm sạch giao diện web (nền tối, ẩn banner "Tải ứng dụng" và thanh bên trên màn hình nhỏ).
    /// Không chạm vào network/API hay logic bảo mật của trang.
    private static func cleanChromeJS(hideSidebar: Bool, focusComments: Bool) -> String {
        let sidebarCSS = hideSidebar ? """
        [data-e2e="nav-side"],
        div[class*="DivSideNavContainer"],
        div[class*="DivSideNavPlaceholderContainer"],
        aside {
          display: none !important;
          width: 0 !important;
          min-width: 0 !important;
        }
        main, [class*="DivBodyContainer"], [class*="DivMainContainer"] {
          margin-left: 0 !important;
          padding-left: 0 !important;
          max-width: 100vw !important;
        }
        """ : ""

        let commentCSS = focusComments ? """
        [data-e2e="tiktok-logo"],
        [class*="DivHeaderContainer"],
        header {
          display: none !important;
        }
        """ : ""

        return """
        (() => {
          try {
            const id = 'awe-clean-style';
            if (!document.getElementById(id)) {
              const s = document.createElement('style');
              s.id = id;
              s.textContent = `
                html, body {
                  background-color: #121212 !important;
                  color-scheme: dark !important;
                  overflow-x: hidden !important;
                }
                [class*="DivPromoteContainer"],
                [class*="DivBottomBanner"],
                [class*="DivAppBanner"],
                [data-e2e="open-app-banner"],
                [class*="DivFooterContainer"],
                [class*="DivCookieBanner"] {
                  display: none !important;
                }
                \(sidebarCSS)
                \(commentCSS)
              `;
              (document.head || document.documentElement).appendChild(s);
            }
            if (\(focusComments ? "true" : "false")) {
              let tries = 0;
              const t = setInterval(() => {
                tries++;
                const el = document.querySelector('[data-e2e="comment-list"]')
                  || document.querySelector('[class*="DivCommentListContainer"]')
                  || document.querySelector('[data-e2e="comment-icon"]');
                if (el) {
                  try {
                    if (el.getAttribute('data-e2e') === 'comment-icon') el.click();
                    else el.scrollIntoView({ behavior: 'instant', block: 'start' });
                  } catch (e) {}
                  clearInterval(t);
                }
                if (tries >= 20) clearInterval(t);
              }, 300);
            }
          } catch (e) {}
        })();
        """
    }
}
