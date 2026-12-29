// SPDX-License-Identifier: GPL-3.0-only
// Lớp TikTok: một WKWebView ẩn mở www.tiktok.com và chỉ dùng làm "proxy ký request".
// Request được phát từ chính trang TikTok (XHR), SDK bảo mật của trang tự gắn chữ ký
// (X-Bogus / X-Gnarly / msToken). Ứng dụng không tự cài đặt thuật toán ký nào.
import Foundation
import UIKit
import WebKit

typealias TTJSON = [String: Any]

enum TTConfig {
    static let origin = URL(string: "https://www.tiktok.com/")!
    /// Trang web TikTok bản máy tính (API web chỉ đầy đủ ở bản này)
    static let desktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    /// Trang đăng nhập dùng giao diện điện thoại cho dễ thao tác
    static let mobileUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"
    /// Tên miền cookie của TikTok, dùng khi đăng xuất / xuất đăng nhập
    static let cookieDomains = ["tiktok.com", "tiktokv.com", "tiktokw.us", "tiktokv.us", "tiktok.us"]

    static func isOurs(_ domain: String) -> Bool {
        let d = domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return cookieDomains.contains { d == $0 || d.hasSuffix("." + $0) }
    }
}

enum TTError: LocalizedError {
    case notReady, empty, http(Int), api(Int, String), needsLogin, verify
    var errorDescription: String? {
        switch self {
        case .notReady: "Đang tải, vui lòng thử lại"
        case .empty: "TikTok không trả dữ liệu, vui lòng thử lại"
        case .http(let s): "Lỗi mạng (\(s))"
        case .api(let c, let m): m.isEmpty ? "TikTok báo lỗi (\(c))" : m
        case .needsLogin: "Vui lòng đăng nhập TikTok"
        case .verify: "TikTok yêu cầu xác minh. Hãy mở Cài đặt › Mở trang TikTok để xác minh"
        }
    }
}

@MainActor
final class TTWeb: NSObject, WKNavigationDelegate {
    static let shared = TTWeb()

    private(set) var webIfLoaded: WKWebView?
    private var ready = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var dead = false

    var web: WKWebView {
        if let webIfLoaded { return webIfLoaded }
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.mediaTypesRequiringUserActionForPlayback = .all
        cfg.allowsInlineMediaPlayback = true
        cfg.allowsPictureInPictureMediaPlayback = false
        cfg.userContentController.addUserScript(WKUserScript(source: Self.noMediaJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 800), configuration: cfg)
        w.customUserAgent = TTConfig.desktopUA
        w.navigationDelegate = self
        webIfLoaded = w
        Self.attach(w)
        ready = false
        w.load(URLRequest(url: TTConfig.origin))
        return w
    }

    /// Phải nằm trong cửa sổ thì script mới chạy; đặt ở lớp dưới cùng, bị giao diện che kín.
    private static func attach(_ w: WKWebView) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard let window = scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first else { return }
        w.isUserInteractionEnabled = false
        w.accessibilityElementsHidden = true
        w.alpha = 0.01
        window.insertSubview(w, at: 0)
    }

    func reload() {
        ready = false
        dead = false
        webIfLoaded?.load(URLRequest(url: TTConfig.origin))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // SDK bảo mật cần chút thời gian để móc vào XHR sau khi trang tải xong
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            self.ready = true
            self.release()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }

    private func failed(_ error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        AweClient.log("TTPAGE fail \(ns.code)")
        release()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        dead = true
        ready = false
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        let s = action.request.url?.scheme?.lowercased() ?? ""
        // Trang ẩn không được tự chuyển sang trang khác ngoài TikTok (ví dụ mở App Store)
        decisionHandler(["http", "https", "about", "blob", "data"].contains(s) ? .allow : .cancel)
    }

    private func release() {
        let w = waiters
        waiters.removeAll()
        w.forEach { $0.resume() }
    }

    private func waitReady() async {
        if dead { reload() }
        _ = web
        if ready { return }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            waiters.append(c)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(15))
                guard let self, !self.waiters.isEmpty else { return }
                self.release()
            }
        }
    }

    /// Gửi một request từ trong trang TikTok, trả về JSON đã giải mã.
    /// - path: đường dẫn tương đối (vd. "/api/recommend/item_list/") hoặc URL tuyệt đối (webcast.tiktok.com)
    /// - form: thân POST dạng x-www-form-urlencoded (không có = GET)
    func request(_ path: String, method: String = "GET", query: [String: String] = [:], form: [String: String]? = nil,
                 fromPage: String = "fyp", attempts: Int = 2) async throws -> TTJSON {
        var last: Error = TTError.notReady
        for attempt in 0..<attempts {
            await waitReady()
            do {
                let body = form.map { f in f.map { "\(Self.enc($0))=\(Self.enc($1))" }.joined(separator: "&") } ?? ""
                let r = try await web.callAsyncJavaScript(Self.requestJS, arguments: [
                    "path": path, "method": method, "query": query, "form": body, "page": fromPage,
                ], contentWorld: .page)
                guard let s = r as? String, let d = s.data(using: .utf8),
                      let env = (try? JSONSerialization.jsonObject(with: d)) as? TTJSON else { throw TTError.empty }
                let status = (env["s"] as? Int) ?? (env["s"] as? NSNumber)?.intValue ?? 0
                let text = env["b"] as? String ?? ""
                guard status == 200 else { throw TTError.http(status) }
                guard !text.isEmpty, let td = text.data(using: .utf8),
                      let json = (try? JSONSerialization.jsonObject(with: td)) as? TTJSON else {
                    // TikTok trả 200 rỗng khi chữ ký chưa sẵn sàng → nạp lại trang rồi thử lại
                    throw TTError.empty
                }
                try Self.check(json)
                return json
            } catch let e as TTError {
                last = e
                switch e {
                case .needsLogin, .api: throw e
                case .empty where attempt == 0: reload()
                default: break
                }
            } catch {
                last = error
                AweClient.log("TTPAGE js-error \((error as NSError).userInfo["WKJavaScriptExceptionMessage"] ?? error.localizedDescription)")
            }
            try? await Task.sleep(for: .milliseconds(600 * (attempt + 1)))
        }
        throw last
    }

    /// Mã lỗi chung của API web TikTok
    private static func check(_ j: TTJSON) throws {
        let code = j.int("statusCode", "status_code")
        guard code != 0 else { return }
        let msg = j.str("statusMsg", "status_msg", "message") ?? ""
        if code == 8 || code == 10_202 || msg.localizedCaseInsensitiveContains("login") { throw TTError.needsLogin }
        if code == 10_000 || code == 10_101 || msg.localizedCaseInsensitiveContains("verif") { throw TTError.verify }
        throw TTError.api(code, msg)
    }

    static func enc(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?/#")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// Ghép tham số chung giống trang web gửi, rồi gửi bằng XHR (SDK của trang tự ký).
    static let requestJS = #"""
    const ck = (n) => { const m = document.cookie.match(new RegExp('(?:^|; )' + n + '=([^;]*)')); return m ? decodeURIComponent(m[1]) : ''; };
    let ctx = window.__ttCtx;
    if (!ctx) {
      ctx = { wid: '', region: '', lang: navigator.language || 'en' };
      try {
        const s = document.getElementById('__UNIVERSAL_DATA_FOR_REHYDRATION__');
        const j = JSON.parse(s.textContent);
        const a = (j.__DEFAULT_SCOPE__ || {})['webapp.app-context'] || {};
        ctx.wid = a.wid || ''; ctx.region = a.region || ''; ctx.lang = a.language || ctx.lang;
      } catch (e) {}
      if (ctx.wid) window.__ttCtx = ctx;
    }
    const u = new URL(path, location.origin);
    const common = {
      aid: '1988', app_language: ctx.lang, app_name: 'tiktok_web', browser_language: navigator.language,
      browser_name: 'Mozilla', browser_online: 'true', browser_platform: navigator.platform,
      browser_version: navigator.appVersion, channel: 'tiktok_web', cookie_enabled: 'true',
      device_id: ctx.wid, device_platform: 'web_pc', focus_state: 'true', from_page: page,
      history_len: String(history.length), is_fullscreen: 'false', is_page_visible: 'true', os: 'mac',
      priority_region: ctx.region, referer: '', region: ctx.region, screen_height: String(screen.height),
      screen_width: String(screen.width), tz_name: Intl.DateTimeFormat().resolvedOptions().timeZone,
      webcast_language: ctx.lang,
    };
    for (const [k, v] of Object.entries(common)) if (!u.searchParams.has(k)) u.searchParams.set(k, v);
    for (const [k, v] of Object.entries(query || {})) u.searchParams.set(k, v);
    const ms = ck('msToken'); if (ms && !u.searchParams.has('msToken')) u.searchParams.set('msToken', ms);
    return await new Promise((resolve) => {
      const x = new XMLHttpRequest();
      x.open(method, u.toString(), true);
      x.withCredentials = true;
      x.timeout = 20000;
      if (method !== 'GET') x.setRequestHeader('Content-Type', 'application/x-www-form-urlencoded; charset=UTF-8');
      const done = (s, b) => resolve(JSON.stringify({ s, b }));
      x.onload = () => done(x.status, x.responseText || '');
      x.onerror = () => done(0, '');
      x.ontimeout = () => done(-1, '');
      x.send(method === 'GET' ? null : (form || ''));
    });
    """#

    /// Trang ẩn không được phát video / âm thanh
    static let noMediaJS = """
    (() => {
      const P = HTMLMediaElement.prototype;
      P.play = function () { try { this.muted = true; this.pause(); } catch (e) {} return Promise.resolve(); };
      const V = HTMLVideoElement.prototype;
      V.webkitEnterFullscreen = V.webkitEnterFullScreen = function () {};
      for (const key of ['requestFullscreen', 'webkitRequestFullscreen', 'webkitRequestFullScreen']) {
        Element.prototype[key] = function () { return Promise.resolve(); };
      }
    })();
    """
}

// MARK: - Đọc JSON thoải mái (TikTok trộn camelCase / snake_case, số / chuỗi)

extension Dictionary where Key == String, Value == Any {
    func str(_ keys: String...) -> String? {
        for k in keys {
            switch self[k] {
            case let s as String where !s.isEmpty: return s
            case let n as NSNumber: return n.stringValue
            default: continue
            }
        }
        return nil
    }

    func int(_ keys: String...) -> Int {
        for k in keys {
            switch self[k] {
            case let n as NSNumber: return n.intValue
            case let s as String: if let v = Int(s) { return v }
            default: continue
            }
        }
        return 0
    }

    func dbl(_ keys: String...) -> Double {
        for k in keys {
            switch self[k] {
            case let n as NSNumber: return n.doubleValue
            case let s as String: if let v = Double(s) { return v }
            default: continue
            }
        }
        return 0
    }

    func bool(_ keys: String...) -> Bool {
        for k in keys {
            switch self[k] {
            case let n as NSNumber: return n.boolValue
            case let s as String: return s == "1" || s == "true"
            default: continue
            }
        }
        return false
    }

    func obj(_ keys: String...) -> TTJSON? {
        for k in keys { if let o = self[k] as? TTJSON { return o } }
        return nil
    }

    func arr(_ keys: String...) -> [TTJSON] {
        for k in keys { if let a = self[k] as? [TTJSON] { return a } }
        return []
    }

    /// Ảnh có thể là chuỗi, mảng chuỗi, hoặc { url_list / urlList: [...] }
    func url(_ keys: String...) -> String? {
        for k in keys { if let u = TTJSONURL.first(self[k]) { return u } }
        return nil
    }
}

enum TTJSONURL {
    static func first(_ v: Any?) -> String? {
        switch v {
        case let s as String: return s.isEmpty ? nil : s
        case let a as [String]: return a.first { !$0.isEmpty }
        case let a as [Any]: return a.lazy.compactMap { first($0) }.first
        case let o as TTJSON:
            return first(o["url_list"]) ?? first(o["urlList"]) ?? first(o["UrlList"]) ?? first(o["url"])
        default: return nil
        }
    }
}
