// SPDX-License-Identifier: GPL-3.0-only
// Cầu nối gọi toàn bộ API web của TikTok quốc tế thông qua TTWeb (trang ẩn tự ký).
import Foundation

@MainActor
final class TTBridge {
    static let shared = TTBridge()

    var selfSecCache: String?
    var selfUniqueId: String? { selfUniqueCache }
    private var selfUniqueCache: String?
    private var refreshIndex = 0
    private var followCache: [String: Bool] = [:]

    func reload() {
        selfSecCache = nil
        selfUniqueCache = nil
        followCache = [:]
        refreshIndex = 0
        TTWeb.shared.reload()
    }

    func rememberFollow(_ author: DYAweme.Author, followed: Bool) {
        if let s = author.secUid, !s.isEmpty { followCache[s] = followed }
        if let u = author.uid, !u.isEmpty { followCache[u] = followed }
    }

    // MARK: Luồng video (For You / Following / Explore)

    func fetchFeed() async throws -> [DYAweme] {
        refreshIndex += 1
        // 1) Ưu tiên dùng ngay danh sách video For You thật mà trang TikTok đã tự tải (chữ ký chuẩn 100%)
        let captured = await TTWeb.shared.drainCaptured(queue: "recommend").compactMap(TTParse.aweme).filter { $0.isAd != true }
        if !captured.isEmpty {
            AweClient.log("TTFEED captured recommend n=\(captured.count)")
            return captured
        }
        // 2) Thử gọi trực tiếp recommend (1 lần, tránh 429)
        if let j = try? await TTWeb.shared.request("/api/recommend/item_list/", query: [
            "count": "16",
            "pull_type": refreshIndex <= 1 ? "0" : "2",
        ], fromPage: "fyp", attempts: 1) {
            let items = TTParse.items(j, "itemList", "item_list").filter { $0.isAd != true }
            if !items.isEmpty { return items }
        }
        // 3) Dự phòng sang /api/explore/item_list/ (đã xác thực chạy 200 ~400KB ổn định)
        AweClient.log("TTFEED fallback explore")
        return try await exploreFeed()
    }

    func exploreFeed(category: Int = 120) async throws -> [DYAweme] {
        let j = try await TTWeb.shared.request("/api/explore/item_list/", query: [
            "count": "16",
            "categoryType": String(category),
        ], fromPage: "explore")
        return TTParse.items(j, "itemList", "item_list").filter { $0.isAd != true }
    }

    func followFeed(cursor: String) async throws -> (items: [DYAweme], cursor: String, hasMore: Bool) {
        let j = try await TTWeb.shared.request("/api/follow/item_list/", query: [
            "count": "16",
            "cursor": cursor.isEmpty ? "0" : cursor,
        ], fromPage: "following")
        let items = TTParse.items(j, "itemList", "item_list")
        let next = j.str("cursor") ?? ""
        let more = j.bool("hasMore", "has_more") && !items.isEmpty
        return (items, next, more)
    }

    func itemDetail(_ id: String) async throws -> DYAweme {
        let j = try await TTWeb.shared.request("/api/item/detail/", query: ["itemId": id], fromPage: "video")
        if let o = j.obj("itemInfo")?.obj("itemStruct"), let a = TTParse.aweme(o) { return a }
        if let a = TTParse.aweme(j.obj("itemStruct") ?? [:]) { return a }
        throw TTError.empty
    }

    // MARK: Tương tác

    func digg(_ id: String, like: Bool) async throws {
        _ = try await TTWeb.shared.request("/api/commit/item/digg/", method: "POST", query: [
            "aweme_id": id,
            "type": like ? "1" : "0",
        ], form: [:], fromPage: "fyp", attempts: 1)
    }

    func collect(_ id: String, add: Bool) async throws {
        _ = try await TTWeb.shared.request("/api/commit/item/collect/", method: "POST", query: [
            "item_id": id,
            "action": add ? "1" : "0",
        ], form: [:], fromPage: "fyp", attempts: 1)
    }

    func dislike(_ id: String) async throws {
        _ = try await TTWeb.shared.request("/api/commit/item/dislike/", method: "POST", query: [
            "aweme_id": id,
        ], form: [:], fromPage: "fyp", attempts: 1)
    }

    func follow(secUid: String?, uid: String?, on: Bool) async throws {
        var q: [String: String] = [
            "type": on ? "1" : "0",
            "from": "0",
            "from_pre": "-1",
            "channel_id": "3",
        ]
        if let secUid, !secUid.isEmpty { q["sec_user_id"] = secUid }
        if let uid, !uid.isEmpty { q["user_id"] = uid }
        _ = try await TTWeb.shared.request("/api/commit/follow/user/", method: "POST", query: q, form: [:], fromPage: "profile", attempts: 1)
    }

    // MARK: Bình luận

    func comments(_ id: String, cursor: Int) async throws -> (items: [DYComment], cursor: Int, hasMore: Bool, total: Int) {
        let j = try await TTWeb.shared.request("/api/comment/list/", query: [
            "aweme_id": id,
            "count": "20",
            "cursor": String(cursor),
        ], fromPage: "video")
        let items = j.arr("comments").compactMap(TTParse.comment)
        return (items, j.int("cursor"), j.bool("has_more", "hasMore"), j.int("total"))
    }

    func replies(_ id: String, commentID: String, cursor: Int) async throws -> (items: [DYComment], cursor: Int, hasMore: Bool) {
        let j = try await TTWeb.shared.request("/api/comment/list/reply/", query: [
            "item_id": id,
            "comment_id": commentID,
            "count": "20",
            "cursor": String(cursor),
        ], fromPage: "video")
        let items = j.arr("comments").compactMap(TTParse.comment)
        return (items, j.int("cursor"), j.bool("has_more", "hasMore"))
    }

    func publishComment(_ id: String, text: String, replyID: String?, replyToReplyID: String?) async throws -> DYComment {
        var q: [String: String] = ["aweme_id": id, "text": text]
        if let replyID, !replyID.isEmpty { q["reply_id"] = replyID }
        if let replyToReplyID, !replyToReplyID.isEmpty { q["reply_to_reply_id"] = replyToReplyID }
        let j = try await TTWeb.shared.request("/api/comment/publish/", method: "POST", query: q, form: [:], fromPage: "video", attempts: 1)
        if let c = j.obj("comment").flatMap(TTParse.comment) { return c }
        // Fallback nếu server không trả object comment đầy đủ
        return DYComment(id: UUID().uuidString, text: text, name: AweClient.shared.me?.author.name ?? "Tôi",
                         avatar: AweClient.shared.me?.author.avatar?.absoluteString, digg: 0,
                         time: Date.now.timeIntervalSince1970, replies: 0, ip: nil, sec: selfSecCache)
    }

    func diggComment(_ cid: String, awemeID: String, like: Bool) async throws {
        _ = try await TTWeb.shared.request("/api/comment/digg/", method: "POST", query: [
            "aweme_id": awemeID,
            "cid": cid,
            "action": like ? "1" : "0",
        ], form: [:], fromPage: "video", attempts: 1)
    }

    func deleteComment(_ cid: String) async throws {
        _ = try await TTWeb.shared.request("/api/comment/delete/", method: "POST", query: ["cid": cid], form: [:], fromPage: "video", attempts: 1)
    }

    // MARK: Hồ sơ & Danh sách

    func selfProfile() async throws -> DYUser {
        // Ưu tiên lấy dữ liệu đã nạp sẵn trong trang TikTok (nhanh, đủ avatar + uniqueId)
        let hydrated = await TTWeb.shared.hydratedUser()
        var sec = hydrated?.str("secUid", "sec_uid") ?? ""
        var unique = hydrated?.str("uniqueId", "unique_id") ?? ""
        var name = hydrated?.str("nickName", "nickname", "uniqueId") ?? ""
        var avatar = hydrated?.url("avatarUri", "avatarThumb", "avatarMedium")
        var uid = hydrated?.str("uid", "id") ?? ""

        if sec.isEmpty || unique.isEmpty {
            let j = try await TTWeb.shared.request("/passport/web/account/info/", fromPage: "profile", attempts: 1)
            let data = j.obj("data") ?? j
            if sec.isEmpty { sec = data.str("sec_user_id", "secUid") ?? "" }
            if unique.isEmpty { unique = data.str("username", "unique_id", "uniqueId") ?? "" }
            if name.isEmpty { name = data.str("screen_name", "nickname", "username") ?? "" }
            if avatar == nil { avatar = data.url("avatar_url", "avatar_thumb") }
            if uid.isEmpty { uid = data.str("user_id_str", "user_id") ?? "" }
        }
        if !sec.isEmpty { selfSecCache = sec }
        if !unique.isEmpty { selfUniqueCache = unique }
        if !sec.isEmpty || !unique.isEmpty,
           let detail = try? await userProfile(secUid: sec.isEmpty ? nil : sec, uniqueId: unique.isEmpty ? nil : unique) {
            return detail
        }
        guard !sec.isEmpty else { throw TTError.needsLogin }
        return DYUser(name: name.isEmpty ? "Tôi" : name,
                      avatar: avatar, signature: "",
                      secUid: sec, uid: uid,
                      followers: 0, following: 0, likes: 0, works: 0, ip: nil, cover: nil)
    }

    func userProfile(secUid: String?, uniqueId: String? = nil) async throws -> DYUser {
        var q: [String: String] = [:]
        if let secUid, !secUid.isEmpty { q["secUid"] = secUid }
        if let uniqueId, !uniqueId.isEmpty { q["uniqueId"] = uniqueId }
        let j = try await TTWeb.shared.request("/api/user/detail/", query: q, fromPage: "profile", attempts: 1)
        let info = j.obj("userInfo") ?? j
        if let u = TTParse.user(info) {
            let rel = info.obj("user")?.int("relation") ?? 0
            if !u.secUid.isEmpty { followCache[u.secUid] = rel > 0 }
            return u
        }
        throw TTError.empty
    }

    func isFollowing(_ author: DYAweme.Author) async -> Bool {
        if let sec = author.secUid, let cached = followCache[sec] { return cached }
        if let sec = author.secUid, let _ = try? await userProfile(secUid: sec), let cached = followCache[sec] { return cached }
        return (author.follow ?? 0) > 0
    }

    func userPosts(_ secUid: String, cursor: String) async throws -> (items: [DYAweme], cursor: String, hasMore: Bool) {
        let j = try await TTWeb.shared.request("/api/post/item_list/", query: [
            "secUid": secUid,
            "count": "30",
            "cursor": cursor.isEmpty ? "0" : cursor,
        ], fromPage: "profile")
        let items = TTParse.items(j, "itemList", "item_list")
        return (items, j.str("cursor") ?? "", j.bool("hasMore", "has_more") && !items.isEmpty)
    }

    func myList(_ kind: Library, cursor: String) async throws -> (items: [DYAweme], cursor: String, hasMore: Bool) {
        let sec: String
        if let s = selfSecCache, !s.isEmpty { sec = s } else { sec = try await selfProfile().secUid }
        let path: String
        switch kind {
        case .posts: path = "/api/post/item_list/"
        case .likes: path = "/api/favorite/item_list/"
        case .collects: path = "/api/user/collect/item_list/"
        case .history: return ([], "", false)
        }
        let j = try await TTWeb.shared.request(path, query: [
            "secUid": sec,
            "count": "30",
            "cursor": cursor.isEmpty ? "0" : cursor,
        ], fromPage: "profile")
        let items = TTParse.items(j, "itemList", "item_list")
        return (items, j.str("cursor") ?? "", j.bool("hasMore", "has_more") && !items.isEmpty)
    }

    func followingUsers() async -> [DYAweme.Author] {
        guard let sec = selfSecCache, !sec.isEmpty else { return [] }
        guard let j = try? await TTWeb.shared.request("/api/user/list/", query: [
            "secUid": sec, "scene": "21", "count": "30", "minCursor": "0", "maxCursor": "0",
        ], fromPage: "profile") else { return [] }
        return j.arr("userList").compactMap { $0.obj("user").map(TTParse.author) }
    }

    // MARK: Tìm kiếm

    func searchPosts(_ keyword: String, offset: String) async throws -> (items: [DYAweme], cursor: String, hasMore: Bool) {
        let j = try await TTWeb.shared.request("/api/search/general/full/", query: [
            "keyword": keyword,
            "offset": offset.isEmpty ? "0" : offset,
            "search_source": "normal_search",
        ], fromPage: "search")
        let items = j.arr("data").compactMap { $0.obj("item").flatMap(TTParse.aweme) }
        let cursor = j.str("cursor") ?? String((Int(offset) ?? 0) + items.count)
        let more = (j.int("has_more") > 0 || j.bool("hasMore")) && !items.isEmpty
        return (items, cursor, more)
    }

    func searchUsers(_ keyword: String, offset: String) async throws -> (items: [DYAweme.Author], cursor: String, hasMore: Bool) {
        let j = try await TTWeb.shared.request("/api/search/user/full/", query: [
            "keyword": keyword,
            "cursor": offset.isEmpty ? "0" : offset,
            "search_source": "normal_search",
        ], fromPage: "search")
        let items = j.arr("user_list").compactMap { $0.obj("user_info").map(TTParse.author) }
        let cursor = j.str("cursor") ?? String((Int(offset) ?? 0) + items.count)
        let more = (j.int("has_more") > 0 || j.bool("hasMore")) && !items.isEmpty
        return (items, cursor, more)
    }

    func suggest(_ keyword: String) async -> [String] {
        guard let j = try? await TTWeb.shared.request("/api/search/suggest/", query: ["keyword": keyword], fromPage: "search", attempts: 1) else { return [] }
        return j.arr("sug_list").compactMap { $0.str("content") }
    }

    func guesses() async -> [Guess] {
        guard let j = try? await TTWeb.shared.request("/api/search/discover/", query: ["count": "12"], fromPage: "search", attempts: 1) else { return [] }
        return j.arr("data").compactMap { o in
            guard let w = o.str("word", "title", "content") else { return nil }
            return Guess(word: w, isHot: o.int("word_type", "hot_value") > 0)
        }
    }

    // MARK: TikTok LIVE (dùng URLSession trực tiếp để không bị CORS webcast.tiktok.com)

    func liveRooms() async throws -> [DYLiveRoom] {
        let j = try await TTWeb.shared.directGET("https://webcast.tiktok.com/webcast/feed/", query: [
            "aid": "1988",
            "app_name": "tiktok_web",
            "channel_id": "1111006",
            "content_type": "0",
            "device_platform": "web_pc",
            "req_from": "pc_web_suggested",
        ])
        return j.arr("data").compactMap { ($0.obj("data") ?? $0) }.compactMap(TTParse.liveRoom)
    }

    func followedLiveRooms() async -> [DYLiveRoom] {
        guard let j = try? await TTWeb.shared.directGET("https://webcast.tiktok.com/webcast/feed/", query: [
            "aid": "1988",
            "app_name": "tiktok_web",
            "channel_id": "1111006",
            "content_type": "0",
            "device_platform": "web_pc",
            "req_from": "pc_web_following",
        ]) else { return [] }
        return j.arr("data").compactMap { ($0.obj("data") ?? $0) }.compactMap(TTParse.liveRoom)
    }

    func resolveLiveRoom(uniqueId: String) async throws -> DYLiveRoom {
        let j = try await TTWeb.shared.request("/api-live/user/room/", query: [
            "uniqueId": uniqueId,
            "sourceType": "54",
        ], fromPage: "live")
        guard let room = j.obj("data")?.obj("liveRoom") ?? j.obj("data"), let parsed = TTParse.liveRoom(room) else {
            throw AweError.failed("Phiên LIVE đã kết thúc")
        }
        return parsed
    }

    // MARK: Thông báo tương tác

    func notices(group: Notice.Group, maxTime: Int) async throws -> (items: [DYNotice], maxTime: Int, hasMore: Bool) {
        let g: Int
        switch group {
        case .all: g = 500
        case .likes: g = 3
        case .comments: g = 2
        case .mentions: g = 6
        case .fans: g = 7
        }
        let groupList = #"[{"count":20,"is_mark_read":1,"group":\#(g),"max_time":\#(maxTime),"min_time":0}]"#
        let j = try await TTWeb.shared.request("/api/notice/multi/", query: [
            "group_list": groupList,
        ], fromPage: "inbox")
        let first = j.arr("notice_lists").first ?? j
        let items = first.arr("notice_list").compactMap(TTParse.notice)
        let next = first.int("max_time")
        let more = first.bool("has_more") && !items.isEmpty
        return (items, next, more)
    }

    func unreadNoticeCount() async -> Int? {
        guard let j = try? await TTWeb.shared.request("/api/notice/count/", query: ["source": "1"], fromPage: "fyp", attempts: 1) else { return nil }
        return j.arr("notice_count").reduce(0) { $0 + $1.int("count") }
    }
}
