// SPDX-License-Identifier: GPL-3.0-only
// Trạng thái đăng nhập TikTok: đọc cookie trong WKWebsiteDataStore.default().
// Đăng nhập xong ở trang web (hiện cho người dùng) là toàn bộ app dùng chung phiên đó.
import Foundation
import WebKit

@MainActor
final class TTSession: NSObject, WKHTTPCookieStoreObserver {
    static let shared = TTSession()

    /// Chuỗi Cookie cho CDN video của TikTok (cần tt_chain_token… nếu không sẽ 403)
    nonisolated(unsafe) static var mediaCookie = ""
    private var lastLoggedIn: Bool?
    private var started = false
    /// Đang tự xoá cookie (đăng xuất) thì không bắn thông báo đổi phiên giữa chừng
    var muted = false

    func start() async {
        guard !started else { return }
        started = true
        WKWebsiteDataStore.default().httpCookieStore.add(self)
        lastLoggedIn = await loggedIn()
        await refreshMediaCookie()
    }

    nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        Task { @MainActor in await self.changed() }
    }

    private func changed() async {
        await refreshMediaCookie()
        guard !muted else { return }
        let now = await loggedIn()
        if let lastLoggedIn, lastLoggedIn != now {
            AweClient.log("TTSESSION changed loggedIn=\(now)")
            NotificationCenter.default.post(name: .aweSessionChanged, object: nil)
        }
        lastLoggedIn = now
    }

    func cookies() async -> [HTTPCookie] {
        await WKWebsiteDataStore.default().httpCookieStore.allCookies().filter { TTConfig.isOurs($0.domain) }
    }

    func loggedIn() async -> Bool {
        await cookies().contains { ($0.name == "sessionid" || $0.name == "sessionid_ss") && !$0.value.isEmpty }
    }

    private func refreshMediaCookie() async {
        let list = await cookies().filter { $0.domain.hasSuffix("tiktok.com") }
        Self.mediaCookie = list.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    // MARK: Đăng xuất / xuất / nhập

    func clear() async {
        muted = true
        defer { muted = false }
        let store = WKWebsiteDataStore.default()
        for c in await cookies() { await store.httpCookieStore.deleteCookie(c) }
        let types: Set<String> = [WKWebsiteDataTypeLocalStorage, WKWebsiteDataTypeSessionStorage, WKWebsiteDataTypeIndexedDBDatabases, WKWebsiteDataTypeCookies]
        let records = await store.dataRecords(ofTypes: types).filter { TTConfig.isOurs($0.displayName) }
        await store.removeData(ofTypes: types, for: records)
        lastLoggedIn = false
        await refreshMediaCookie()
    }

    private struct Saved: Codable { let name, value, domain, path: String; let expires: Double?; let secure: Bool }

    /// Toàn bộ cookie TikTok của thiết bị này. Tương đương chính tài khoản, chỉ người dùng tự xuất.
    func export() async throws -> URL {
        let list = await cookies().map { Saved(name: $0.name, value: $0.value, domain: $0.domain, path: $0.path, expires: $0.expiresDate?.timeIntervalSince1970, secure: $0.isSecure) }
        guard list.contains(where: { $0.name == "sessionid" }) else { throw AweError.failed("Chưa đăng nhập") }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tiktok-login.json")
        try JSONEncoder().encode(list).write(to: url, options: .atomic)
        return url
    }

    func use(_ data: Data) async throws {
        guard let list = try? JSONDecoder().decode([Saved].self, from: data), list.contains(where: { $0.name == "sessionid" }) else {
            throw AweError.failed("Tệp đăng nhập không hợp lệ")
        }
        muted = true
        defer { muted = false }
        let store = WKWebsiteDataStore.default().httpCookieStore
        for s in list {
            var p: [HTTPCookiePropertyKey: Any] = [.name: s.name, .value: s.value, .domain: s.domain, .path: s.path]
            if let e = s.expires { p[.expires] = Date(timeIntervalSince1970: e) }
            if s.secure { p[.secure] = "TRUE" }
            if let c = HTTPCookie(properties: p) { await store.setCookie(c) }
        }
        lastLoggedIn = true
        await refreshMediaCookie()
    }
}
