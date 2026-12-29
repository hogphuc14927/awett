// SPDX-License-Identifier: GPL-3.0-only
// Lớp TikTok: một WKWebView ẩn mở www.tiktok.com và chỉ dùng làm "proxy ký request".
// Request được phát từ chính trang TikTok (XHR), SDK bảo mật của trang tự gắn chữ ký
// (X-Bogus / X-Gnarly / msToken). Sau khi SDK sẵn sàng, trang được dọn DOM + chặn tải
// ảnh/video/font/CSS để giảm tối đa CPU/RAM và tránh lag trên iPhone.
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
        case .notReady: "Đang kết nối TikTok, vui lòng thử lại"
        case .empty: "TikTok không trả dữ liệu, hãy mở Cài đặt › Mở trang TikTok để kiểm tra xác minh"
        case .http(let s): s == -1 ? "Hết thời gian chờ kết nối TikTok" : "Lỗi mạng (\(s))"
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
    private var loading = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var dead = false
    private var lastReload = Date.distantPast
    private var gen = 0
    private static var ruleList: WKContentRuleList?
    private static var compiledRules = false

    /// Mã thiết bị web dự phòng nếu __UNIVERSAL_DATA_FOR_REHYDRATION__ chưa kịp nạp
    private static let fallbackDeviceID: String = {
        let k = "tt.web.device_id"
        if let v = UserDefaults.standard.string(forKey: k), !v.isEmpty { return v }
        let v = "7" + (0..<18).map { _ in String(Int.random(in: 0...9)) }.joined()
        UserDefaults.standard.set(v, forKey: k)
        return v
    }()

    var web: WKWebView {
        if let webIfLoaded { return webIfLoaded }
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.mediaTypesRequiringUserActionForPlayback = .all
        cfg.allowsInlineMediaPlayback = true
        cfg.allowsPictureInPictureMediaPlayback = false
        cfg.userContentController.addUserScript(WKUserScript(source: Self.noMediaJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        cfg.userContentController.addUserScript(WKUserScript(source: Self.sniffJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if let rules = Self.ruleList {
            cfg.userContentController.add(rules)
        } else if !Self.compiledRules {
            Self.compiledRules = true
            Self.compileRules { [weak self] list in
                guard let list else { return }
                Self.ruleList = list
                self?.webIfLoaded?.configuration.userContentController.add(list)
            }
        }
        // Giữ kích thước hợp lệ nhưng nằm sau UI chính, không nhận chạm
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 800), configuration: cfg)
        w.customUserAgent = TTConfig.desktopUA
        w.navigationDelegate = self
        webIfLoaded = w
        Self.attach(w)
        startLoad(w)
        return w
    }

    /// Chỉ chặn tải luồng media (video/audio) trong trang ký ẩn để không phát nền tốn CPU/RAM,
    /// giữ nguyên DOM/CSS/font để webmssdk của TikTok ký X-Bogus / X-Gnarly hợp lệ.
    private static func compileRules(_ done: @escaping @MainActor (WKContentRuleList?) -> Void) {
        let json = """
        [
          {"trigger":{"url-filter":".*","resource-type":["media"]},"action":{"type":"block"}}
        ]
        """
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "tt.signer.nomedia", encodedContentRuleList: json) { list, _ in
            Task { @MainActor in done(list) }
        }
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

    private func startLoad(_ w: WKWebView) {
        gen += 1
        ready = false
        loading = true
        dead = false
        lastReload = .now
        w.load(URLRequest(url: TTConfig.origin))
    }

    func reload() {
        guard let w = webIfLoaded else { return }
        startLoad(w)
    }

    /// Nạp lại có giới hạn thời gian để tránh nhiều request đồng thời phá lẫn nhau
    private func reloadIfAllowed() {
        guard Date.now.timeIntervalSince(lastReload) >= 25 else { return }
        AweClient.log("TTPAGE reload-after-empty")
        reload()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let currentGen = gen
        Task { @MainActor [weak self] in
            guard let self else { return }
            // Chờ SDK bảo mật webmssdk (byted_acrawler + msToken / hook) khởi tạo xong;
            // KHÔNG xoá DOM/CSS vì TikTok kiểm tra fingerprint DOM khi ký X-Bogus/X-Gnarly.
            let state = await self.waitHooks(seconds: 6, gen: currentGen)
            guard self.gen == currentGen else { return }
            self.loading = false
            self.ready = true
            self.release()
            AweClient.log("TTPAGE ready \(state)")
        }
    }

    private func waitHooks(seconds: Double, gen targetGen: Int) async -> String {
        let deadline = Date().addingTimeInterval(seconds)
        let js = #"(() => { const n = f => { try { return !/native code/.test(f().toString()) ? 1 : 0 } catch (e) { return 0 } }; const a = typeof window.byted_acrawler !== 'undefined' ? 1 : 0; const ms = (document.cookie || '').includes('msToken=') ? 1 : 0; const x = n(() => XMLHttpRequest.prototype.send); const f = n(() => window.fetch); return 'a' + a + 'x' + x + 'f' + f + 'm' + ms; })()"#
        var last = "a0x0f0m0"
        while Date() < deadline, gen == targetGen {
            last = (try? await webIfLoaded?.evaluateJavaScript(js)) as? String ?? last
            if last.contains("a1") && (last.contains("x1") || last.contains("f1")) {
                return last
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
        return last
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }

    private func failed(_ error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        AweClient.log("TTPAGE fail \(ns.code)")
        loading = false
        release()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        dead = true
        ready = false
        loading = false
        AweClient.log("TTPAGE terminated")
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        let s = action.request.url?.scheme?.lowercased() ?? ""
        // Chặn trang ẩn tự chuyển hướng ra ngoài TikTok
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
                try? await Task.sleep(for: .seconds(10))
                guard let self, !self.waiters.isEmpty else { return }
                self.release()
            }
        }
    }

    /// Lấy danh sách video thật do chính trang TikTok vừa tải (đã ký chuẩn 100%, không cần tự gọi lại)
    func drainCaptured(queue name: String) async -> [TTJSON] {
        await waitReady()
        let js = """
        try {
          const q = window.__ttQueues && window.__ttQueues[\(Self.jsString(name))];
          if (!q || !q.length) return '';
          const out = q.splice(0, q.length);
          return JSON.stringify(out);
        } catch (e) { return ''; }
        """
        guard let raw = (try? await web.evaluateJavaScript(js)) as? String, !raw.isEmpty,
              let d = raw.data(using: .utf8),
              let arr = (try? JSONSerialization.jsonObject(with: d)) as? [TTJSON] else { return [] }
        return arr
    }

    private static func jsString(_ s: String) -> String {
        let d = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data()
        let arr = String(decoding: d, as: UTF8.self)
        return String(arr.dropFirst().dropLast())
    }

    /// Đọc thông tin tài khoản hiện tại trực tiếp từ __UNIVERSAL_DATA_FOR_REHYDRATION__ (không tốn request mạng)
    func hydratedUser() async -> TTJSON? {
        await waitReady()
        let js = #"""
        try {
          if (window.__ttUser) return JSON.stringify(window.__ttUser);
          const s = document.getElementById('__UNIVERSAL_DATA_FOR_REHYDRATION__');
          if (!s) return '';
          const j = JSON.parse(s.textContent);
          const u = ((j.__DEFAULT_SCOPE__ || {})['webapp.app-context'] || {}).user;
          if (u && (u.secUid || u.uid)) { window.__ttUser = u; return JSON.stringify(u); }
        } catch (e) {}
        return '';
        """#
        guard let raw = (try? await web.evaluateJavaScript(js)) as? String, !raw.isEmpty,
              let d = raw.data(using: .utf8),
              let j = (try? JSONSerialization.jsonObject(with: d)) as? TTJSON else { return nil }
        return j
    }

    /// Gọi trực tiếp bằng URLSession (không bị CORS như fetch trong WKWebView, dùng cho webcast.tiktok.com).
    func directGET(_ urlString: String, query: [String: String] = [:]) async throws -> TTJSON {
        guard var comp = URLComponents(string: urlString) else { throw TTError.empty }
        var items = comp.queryItems ?? []
        for (k, v) in query { items.append(URLQueryItem(name: k, value: v)) }
        comp.queryItems = items
        guard let url = comp.url else { throw TTError.empty }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue(TTConfig.desktopUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.tiktok.com/", forHTTPHeaderField: "Referer")
        if !TTSession.mediaCookie.isEmpty { req.setValue(TTSession.mediaCookie, forHTTPHeaderField: "Cookie") }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        AweClient.log("TTDIRECT \(url.host ?? "")\(url.path) http=\(status) len=\(data.count)")
        guard status == 200 else { throw TTError.http(status) }
        guard !data.isEmpty, let json = (try? JSONSerialization.jsonObject(with: data)) as? TTJSON else { throw TTError.empty }
        return json
    }

    /// Gửi một request từ trong trang TikTok, trả về JSON đã giải mã.
    func request(_ path: String, method: String = "GET", query: [String: String] = [:], form: [String: String]? = nil,
                 fromPage: String = "fyp", attempts: Int = 2) async throws -> TTJSON {
        var last: Error = TTError.notReady
        for attempt in 0..<attempts {
            await waitReady()
            do {
                let body = form.map { f in f.map { "\(Self.enc($0))=\(Self.enc($1))" }.joined(separator: "&") } ?? ""
                let r = try await web.callAsyncJavaScript(Self.requestJS, arguments: [
                    "path": path, "method": method, "query": query, "form": body, "page": fromPage,
                    "fallbackDid": Self.fallbackDeviceID,
                ], contentWorld: .page)
                guard let s = r as? String, let d = s.data(using: .utf8),
                      let env = (try? JSONSerialization.jsonObject(with: d)) as? TTJSON else {
                    AweClient.log("TTAPI \(path) nil-env")
                    throw TTError.empty
                }
                let status = (env["s"] as? Int) ?? (env["s"] as? NSNumber)?.intValue ?? 0
                let text = env["b"] as? String ?? ""
                let sample = text.count > 0 && text.count < 120 ? " body=\(text.replacingOccurrences(of: "\n", with: " "))" : ""
                AweClient.log("TTAPI \(path) http=\(status) len=\(text.count)\(sample)")
                if status == 429 {
                    throw TTError.api(429, "TikTok tạm giới hạn tốc độ (429), vui lòng chờ vài giây rồi thử lại")
                }
                guard status == 200 else { throw TTError.http(status) }
                guard !text.isEmpty, let td = text.data(using: .utf8),
                      let json = (try? JSONSerialization.jsonObject(with: td)) as? TTJSON else {
                    throw TTError.empty
                }
                try Self.check(json)
                return json
            } catch let e as TTError {
                last = e
                switch e {
                case .needsLogin, .api, .verify: throw e
                case .empty where attempt == 0 && attempts > 1:
                    reloadIfAllowed()
                default: break
                }
            } catch {
                last = error
                AweClient.log("TTAPI \(path) js-err \((error as NSError).userInfo["WKJavaScriptExceptionMessage"] ?? error.localizedDescription)")
            }
            if attempt + 1 < attempts {
                try? await Task.sleep(for: .milliseconds(500 * (attempt + 1)))
            }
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
    if (!ctx || !ctx.wid) {
      ctx = { wid: '', region: '', lang: navigator.language || 'en', odinId: '' };
      try {
        const s = document.getElementById('__UNIVERSAL_DATA_FOR_REHYDRATION__');
        if (s) {
          const j = JSON.parse(s.textContent);
          const a = (j.__DEFAULT_SCOPE__ || {})['webapp.app-context'] || {};
          ctx.wid = a.wid || ''; ctx.region = a.region || ''; ctx.lang = a.language || ctx.lang;
          ctx.odinId = a.odinId || '';
          if (a.user && (a.user.secUid || a.user.uid)) window.__ttUser = a.user;
        }
      } catch (e) {}
      if (!ctx.wid) ctx.wid = fallbackDid || '';
      window.__ttCtx = ctx;
    }
    const u = new URL(path, location.origin);
    const common = {
      aid: '1988', app_language: ctx.lang, app_name: 'tiktok_web', browser_language: navigator.language,
      browser_name: 'Mozilla', browser_online: 'true', browser_platform: navigator.platform,
      browser_version: navigator.appVersion, channel: 'tiktok_web', cookie_enabled: 'true',
      device_id: ctx.wid, device_platform: 'web_pc', focus_state: 'true', from_page: page,
      history_len: String(history.length), is_fullscreen: 'false', is_page_visible: 'true', os: 'mac',
      priority_region: ctx.region, referer: '', region: ctx.region, screen_height: '800',
      screen_width: '1280', tz_name: Intl.DateTimeFormat().resolvedOptions().timeZone,
      webcast_language: ctx.lang, WebIdLastTime: String(Math.floor(Date.now() / 1000)),
    };
    if (ctx.odinId) common.odinId = ctx.odinId;
    for (const [k, v] of Object.entries(common)) if (!u.searchParams.has(k)) u.searchParams.set(k, v);
    for (const [k, v] of Object.entries(query || {})) u.searchParams.set(k, v);
    const ms = ck('msToken'); if (ms && !u.searchParams.has('msToken')) u.searchParams.set('msToken', ms);
    const vfp = ck('s_v_web_id'); if (vfp && !u.searchParams.has('verifyFp')) u.searchParams.set('verifyFp', vfp);
    if (!u.searchParams.has('data_collection_enabled')) u.searchParams.set('data_collection_enabled', 'true');
    if (!u.searchParams.has('user_is_login')) u.searchParams.set('user_is_login', ck('sessionid') ? 'true' : 'false');
    // Ưu tiên fetch() (webmssdk ký X-Bogus / X-Gnarly ổn định nhất trên fetch); nếu lỗi mạng thì trả về để Swift xử lý
    try {
      const ctrl = new AbortController();
      const timer = setTimeout(() => ctrl.abort(), 12000);
      const opts = { method, credentials: 'include', signal: ctrl.signal };
      if (method !== 'GET') {
        opts.headers = { 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8' };
        opts.body = form || '';
      }
      const res = await fetch(u.toString(), opts);
      clearTimeout(timer);
      const text = await res.text();
      return JSON.stringify({ s: res.status, b: text || '' });
    } catch (err) {
      return await new Promise((resolve) => {
        const x = new XMLHttpRequest();
        x.open(method, u.toString(), true);
        x.withCredentials = true;
        x.timeout = 12000;
        if (method !== 'GET') x.setRequestHeader('Content-Type', 'application/x-www-form-urlencoded; charset=UTF-8');
        const done = (s, b) => resolve(JSON.stringify({ s, b }));
        x.onload = () => done(x.status, x.responseText || '');
        x.onerror = () => done(0, '');
        x.ontimeout = () => done(-1, '');
        x.send(method === 'GET' ? null : (form || ''));
      });
    }
    """#

    /// Dọn sạch DOM + stylesheet sau khi SDK ký đã gắn, tránh WebContent ăn CPU/RAM gây giật lag
    static let quietPageJS = #"""
    (() => { try {
      // Lưu lại context và user trước khi xoá DOM
      const s = document.getElementById('__UNIVERSAL_DATA_FOR_REHYDRATION__');
      if (s && !window.__ttCtx?.wid) {
        try {
          const j = JSON.parse(s.textContent);
          const a = (j.__DEFAULT_SCOPE__ || {})['webapp.app-context'] || {};
          window.__ttCtx = { wid: a.wid || '', region: a.region || '', lang: a.language || navigator.language || 'en', odinId: a.odinId || '' };
          if (a.user && (a.user.secUid || a.user.uid)) window.__ttUser = a.user;
        } catch (e) {}
      }
      document.querySelectorAll('video,audio').forEach(v => { try { v.pause(); v.removeAttribute('src'); v.load(); } catch (e) {} });
      if (document.body) {
        document.body.replaceChildren();
        new MutationObserver(ms => ms.forEach(m => m.addedNodes.forEach(n => {
          if (n.nodeType === 1 && n.tagName !== 'SCRIPT' && n.tagName !== 'IFRAME') n.remove();
        }))).observe(document.body, { childList: true });
      }
      document.querySelectorAll('style,link[rel=stylesheet]').forEach(e => e.remove());
      return 'quiet';
    } catch (e) { return 'err ' + e; } })()
    """#

    /// Theo dõi thụ động phản hồi JSON từ chính trang TikTok (không chặn hay sửa request)
    /// để tái sử dụng luôn dữ liệu For You / Following thật mà không bị lỗi chữ ký hay 429.
    static let sniffJS = #"""
    (() => {
      if (window.__ttSniffed) return;
      window.__ttSniffed = true;
      window.__ttQueues = { recommend: [], follow: [] };
      const save = (url, text) => {
        if (!url || !text || text.length < 50) return;
        let key = null;
        if (url.includes('/api/recommend/item_list')) key = 'recommend';
        else if (url.includes('/api/follow/item_list')) key = 'follow';
        if (!key) return;
        try {
          const j = JSON.parse(text);
          const list = j.itemList || j.item_list;
          if (Array.isArray(list) && list.length) {
            window.__ttQueues[key].push(...list);
            if (window.__ttQueues[key].length > 80) window.__ttQueues[key].splice(0, window.__ttQueues[key].length - 80);
          }
        } catch (e) {}
      };
      const origFetch = window.fetch;
      if (origFetch) {
        window.fetch = function (...args) {
          const url = typeof args[0] === 'string' ? args[0] : (args[0] && args[0].url) || '';
          const p = origFetch.apply(this, args);
          if (url.includes('/api/recommend/item_list') || url.includes('/api/follow/item_list')) {
            p.then(r => { try { r.clone().text().then(t => save(url, t)); } catch (e) {} }).catch(() => {});
          }
          return p;
        };
      }
      const origOpen = XMLHttpRequest.prototype.open;
      const origSend = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.open = function (m, url, ...rest) {
        this.__ttURL = typeof url === 'string' ? url : '';
        return origOpen.call(this, m, url, ...rest);
      };
      XMLHttpRequest.prototype.send = function (...args) {
        if (this.__ttURL && (this.__ttURL.includes('/api/recommend/item_list') || this.__ttURL.includes('/api/follow/item_list'))) {
          this.addEventListener('load', () => { try { save(this.__ttURL, this.responseText); } catch (e) {} });
        }
        return origSend.apply(this, args);
      };
    })();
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
