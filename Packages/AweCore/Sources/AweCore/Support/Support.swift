// SPDX-License-Identifier: GPL-3.0-only
// Cấu hình dùng chung cho tải media của TikTok (CDN đòi User-Agent + Referer + Cookie).
import AVFoundation
import Foundation

enum DouyinWeb {
    static let userAgent = TTConfig.desktopUA
}

/// CDN video/ảnh của TikTok yêu cầu User-Agent, Referer và chuỗi Cookie (tt_chain_token…)
enum DYMedia {
    static var headers: [String: String] {
        var h = [
            "User-Agent": TTConfig.desktopUA,
            "Referer": "https://www.tiktok.com/",
        ]
        if !TTSession.mediaCookie.isEmpty { h["Cookie"] = TTSession.mediaCookie }
        return h
    }

    static var liveHeaders: [String: String] {
        var h = [
            "User-Agent": TTConfig.desktopUA,
            "Referer": "https://www.tiktok.com/",
        ]
        if !TTSession.mediaCookie.isEmpty { h["Cookie"] = TTSession.mediaCookie }
        return h
    }

    static func asset(_ url: URL, live: Bool = false) -> AVURLAsset {
        AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": live ? liveHeaders : headers])
    }
}

struct DYLoginExpired: LocalizedError {
    var errorDescription: String? { "Không thể gửi bình luận, vui lòng thử lại" }
}

struct DYCommentUnconfirmed: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

extension Notification.Name {
    /// Gửi ra sau khi đăng nhập, đăng xuất hoặc đổi tài khoản
    static let aweSessionChanged = Notification.Name("awe.session.changed")
}
