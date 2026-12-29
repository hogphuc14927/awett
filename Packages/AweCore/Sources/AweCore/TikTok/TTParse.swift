// SPDX-License-Identifier: GPL-3.0-only
// Chuyển JSON của API web TikTok sang các model nội bộ có sẵn (DYAweme, DYComment, DYUser…),
// nhờ vậy toàn bộ giao diện cũ dùng lại được nguyên vẹn.
import Foundation

enum TTParse {
    // MARK: Video

    static func aweme(_ j: TTJSON) -> DYAweme? {
        guard let id = j.str("id", "aweme_id", "item_id"), !id.isEmpty else { return nil }
        let v = j.obj("video") ?? [:]
        let a = j.obj("author") ?? [:]
        let st = j.obj("stats") ?? j.obj("statistics") ?? [:]
        let st2 = j.obj("statsV2") ?? [:]
        func stat(_ k: String, _ snake: String) -> Int { max(st.int(k, snake), st2.int(k)) }

        // Bitrate các mức chất lượng: chọn độ phân giải cao nhất (1080p > 720p > 576p), sau đó bitrate cao nhất
        struct Candidate { let res: Int; let bitrate: Int; let url: String }
        var candidates: [Candidate] = []
        for b in v.arr("bitrateInfo", "bit_rate") {
            let pa = b.obj("PlayAddr", "play_addr") ?? [:]
            guard let u = TTJSONURL.first(pa) else { continue }
            let w = pa.int("Width", "width"), h = pa.int("Height", "height")
            let res = min(w, h) > 0 ? min(w, h) : 0
            let br = b.int("Bitrate", "bit_rate")
            if res > 0 { candidates.append(Candidate(res: res, bitrate: br, url: u)) }
        }
        // Ưu tiên chất lượng cao nhất trước; giữ 1 URL tốt nhất cho mỗi mức độ phân giải
        candidates.sort { a, b in a.res != b.res ? a.res > b.res : a.bitrate > b.bitrate }
        var seenRes = Set<Int>()
        let gears: [DYAweme.Gear] = candidates.compactMap { c in
            guard seenRes.insert(c.res).inserted else { return nil }
            return .init(res: c.res, url: c.url)
        }
        let bestPlay = candidates.first?.url
        let saverPlay = candidates.reversed().first { $0.res >= 540 }?.url
        let fallbackPlay = v.str("playAddr") ?? v.url("play_addr")
        let play = bestPlay ?? fallbackPlay ?? v.str("downloadAddr") ?? v.url("download_addr")

        let images = (j.obj("imagePost", "image_post_info")?.arr("images") ?? []).compactMap {
            $0.url("imageURL", "display_image", "image_url")
        }
        let first = j.obj("imagePost", "image_post_info")?.arr("images").first
        let width = v.dbl("width") > 0 ? v.dbl("width") : first?.dbl("imageWidth", "image_width") ?? 0
        let height = v.dbl("height") > 0 ? v.dbl("height") : first?.dbl("imageHeight", "image_height") ?? 0

        let m = j.obj("music") ?? [:]
        let musicTitle = [m.str("title"), m.str("authorName", "author")].compactMap { $0 }.joined(separator: " - ")
        var tags = j.arr("textExtra", "text_extra").compactMap { $0.str("hashtagName", "hashtag_name") }
        if tags.isEmpty { tags = j.arr("challenges").compactMap { $0.str("title") } }

        var x = DYAweme(id: id, desc: j.str("desc") ?? "", width: width, height: height,
                        duration: v.dbl("duration") > 1000 ? v.dbl("duration") / 1000 : v.dbl("duration"),
                        play: images.isEmpty ? play : nil,
                        cover: v.url("cover", "originCover", "origin_cover") ?? j.obj("imagePost")?.url("cover"),
                        images: images, author: author(a), stats: .init(digg: stat("diggCount", "digg_count"), comment: stat("commentCount", "comment_count"),
                                                                        collect: stat("collectCount", "collect_count"), share: stat("shareCount", "share_count"),
                                                                        play: stat("playCount", "play_count")),
                        music: musicTitle, isCollect: j.bool("collected", "is_collected") ? 1 : 0)
        x.poster = v.url("originCover", "origin_cover", "cover")
        x.playAlt = (fallbackPlay != play) ? fallbackPlay : nil
        x.playSaver = (saverPlay != play) ? saverPlay : nil
        x.gears = gears.isEmpty ? nil : gears
        x.musicURL = m.url("playUrl", "play_url")
        x.musicID = m.str("id", "id_str")
        x.userDigged = j.bool("digged", "user_digged") ? 1 : 0
        x.awemeType = images.isEmpty ? 0 : 68
        x.publishedAt = j.dbl("createTime", "create_time")
        x.publicationCountry = j.str("locationCreated", "region")
        x.aiDeclaration = j.str("AIGCDescription", "aigc_description")
        x.hashtagNames = tags.isEmpty ? nil : tags
        x.isAd = j.bool("isAd", "is_ads") ? true : nil
        return x
    }

    static func author(_ a: TTJSON) -> DYAweme.Author {
        // relation: 0 chưa follow, 1 đang follow, 2 bạn bè
        let rel = a.int("relation", "follow_status")
        return .init(name: a.str("nickname", "uniqueId", "unique_id") ?? "Người dùng TikTok",
                     avatar: a.url("avatarThumb", "avatar_thumb", "avatarMedium", "avatar_medium", "avatarLarger"),
                     secUid: a.str("secUid", "sec_uid"), uid: a.str("id", "uid", "id_str"),
                     follow: rel > 0 ? 1 : 0)
    }

    static func items(_ j: TTJSON, _ keys: String...) -> [DYAweme] {
        for k in keys { if let a = j[k] as? [TTJSON] { return a.compactMap(aweme) } }
        return []
    }

    // MARK: Bình luận

    static func comment(_ c: TTJSON) -> DYComment? {
        guard let id = c.str("cid", "id"), !id.isEmpty else { return nil }
        let u = c.obj("user") ?? [:]
        var x = DYComment(id: id, text: c.str("text") ?? "", name: u.str("nickname", "unique_id") ?? "Người dùng TikTok",
                          avatar: u.url("avatar_thumb", "avatarThumb", "avatar_medium"), digg: c.int("digg_count", "diggCount"),
                          time: c.dbl("create_time", "createTime"), replies: c.int("reply_comment_total", "replyCommentTotal"), ip: nil)
        x.sec = u.str("sec_uid", "secUid")
        x.uid = u.str("uid", "id")
        x.userDigged = c.bool("user_digged", "is_digged") ? 1 : 0
        let imgs = c.arr("image_list").compactMap { i -> DYCommentImage? in
            guard let full = i.url("origin_url", "crop_url", "thumb_url") else { return nil }
            return DYCommentImage(thumb: i.url("thumb_url", "crop_url") ?? full, full: full, w: i.obj("origin_url")?.dbl("width") ?? 0, h: i.obj("origin_url")?.dbl("height") ?? 0)
        }
        x.images = imgs.isEmpty ? nil : imgs
        if let r = c.str("reply_to_reply_id"), r != "0" { x.replyTo = r }
        x.replyToName = c.str("reply_to_username", "reply_to_nickname")
        return x
    }

    // MARK: Người dùng

    static func user(_ info: TTJSON) -> DYUser? {
        // /api/user/detail/ → userInfo { user, stats }
        let u = info.obj("user") ?? info
        let s = info.obj("stats") ?? info.obj("statsV2") ?? [:]
        guard let sec = u.str("secUid", "sec_uid"), !sec.isEmpty else { return nil }
        return DYUser(name: u.str("nickname", "uniqueId") ?? "Người dùng TikTok",
                      avatar: u.url("avatarLarger", "avatarMedium", "avatarThumb", "avatar_larger", "avatar_thumb"),
                      signature: u.str("signature") ?? "", secUid: sec, uid: u.str("id", "uid") ?? "",
                      followers: s.int("followerCount", "follower_count"), following: s.int("followingCount", "following_count"),
                      likes: max(s.int("heartCount", "total_favorited"), s.int("heart")), works: s.int("videoCount", "aweme_count"),
                      ip: u.str("region"), cover: nil)
    }

    // MARK: Live

    static func liveRoom(_ r: TTJSON) -> DYLiveRoom? {
        guard let id = r.str("id_str", "id", "roomId", "room_id"), id != "0" else { return nil }
        let owner = r.obj("owner") ?? r.obj("user") ?? [:]
        let su = r.obj("stream_url") ?? [:]
        var flv: [String: String] = [:]
        if let pull = su.obj("flv_pull_url") { for (k, v) in pull { if let s = v as? String, !s.isEmpty { flv[k] = s } } }
        var hls: [String: String] = [:]
        if let h = su.str("hls_pull_url") { hls["HD1"] = h }
        if let map = su.obj("hls_pull_url_map") { for (k, v) in map { if let s = v as? String, !s.isEmpty { hls[k] = s } } }
        // Kiểu mới: stream_data là chuỗi JSON lồng { data: { origin|uhd|hd|sd|ld: { main: { flv, hls } } } }
        if let sd = su.obj("live_core_sdk_data")?.obj("pull_data")?.str("stream_data") { merge(streamData: sd, flv: &flv, hls: &hls) }
        let ownerName = owner.str("nickname", "display_id", "uniqueId") ?? "TikTok LIVE"
        return DYLiveRoom(id: id, webRid: owner.str("display_id", "uniqueId", "unique_id") ?? "", title: r.str("title") ?? ownerName,
                          owner: ownerName, avatar: owner.url("avatar_thumb", "avatarThumb", "avatar_medium"),
                          cover: r.url("cover", "coverUrl"), viewers: compact(r.int("user_count", "userCount")),
                          hls: hls, flv: flv, portrait: (r.int("orientation") != 1),
                          ownerSec: owner.str("sec_uid", "secUid"), ownerUID: owner.str("id_str", "id"), ownerFollow: owner.obj("follow_info")?.int("follow_status"))
    }

    static func merge(streamData: String, flv: inout [String: String], hls: inout [String: String]) {
        guard let d = streamData.data(using: .utf8), let j = (try? JSONSerialization.jsonObject(with: d)) as? TTJSON, let data = j.obj("data") else { return }
        let names = ["origin": "FULL_HD1", "uhd": "FULL_HD1", "hd": "HD1", "sd": "SD1", "ld": "SD2"]
        for (k, key) in names {
            guard let main = data.obj(k)?.obj("main") else { continue }
            if flv[key] == nil, let f = main.str("flv") { flv[key] = f }
            if hls[key] == nil, let h = main.str("hls") { hls[key] = h }
        }
    }

    static func compact(_ n: Int) -> String {
        switch n {
        case ..<1000: return n > 0 ? "\(n)" : ""
        case ..<1_000_000: return String(format: "%.1fK", Double(n) / 1000)
        default: return String(format: "%.1fM", Double(n) / 1_000_000)
        }
    }

    // MARK: Thông báo

    static func notice(_ n: TTJSON) -> DYNotice? {
        guard let id = n.str("nid_str", "nid", "id") else { return nil }
        var action = "Thông báo", detail = "", cover: String?, awemeID: String?, type = n.int("type"), quote: String?, cid: String?
        var who: TTJSON? = nil
        if let d = n.obj("digg") {
            action = "đã thích video của bạn"; who = d.arr("from_user").first ?? d.obj("from_user")
            let aw = d.obj("aweme") ?? [:]; awemeID = aw.str("aweme_id", "id"); cover = videoCover(aw); type = 3
        } else if let c = n.obj("comment") {
            let cm = c.obj("comment") ?? [:]
            action = c.obj("reply_comment") != nil ? "đã trả lời bình luận của bạn" : "đã bình luận"
            who = cm.obj("user"); detail = cm.str("text") ?? ""; cid = cm.str("cid")
            quote = c.obj("reply_comment")?.str("text")
            let aw = c.obj("aweme") ?? [:]; awemeID = aw.str("aweme_id", "id") ?? cm.str("aweme_id"); cover = videoCover(aw); type = 31
        } else if let f = n.obj("follow") {
            action = "đã follow bạn"; who = f.arr("from_user").first ?? f.obj("from_user"); type = 33
        } else if let at = n.obj("at") {
            action = "đã nhắc đến bạn"; who = at.obj("user") ?? at.obj("from_user"); detail = at.str("content", "text") ?? ""
            let aw = at.obj("aweme") ?? [:]; awemeID = aw.str("aweme_id", "id"); cover = videoCover(aw); type = 45
        } else {
            who = n.obj("user") ?? n.obj("from_user")
            detail = n.obj("text_notice")?.str("content", "text") ?? n.str("content") ?? ""
        }
        let a = who ?? [:]
        let author = a.isEmpty ? nil : self.author(a)
        var x = DYNotice(id: id, type: type, time: n.dbl("create_time", "createTime"), name: author?.name ?? "TikTok",
                         avatar: author?.avatar, action: action, detail: detail, cover: cover, awemeID: awemeID,
                         author: author, hasRead: n.bool("has_read", "hasRead"))
        x.quote = quote
        x.cid = cid
        return x
    }

    private static func videoCover(_ aw: TTJSON) -> String? {
        aw.obj("video")?.url("cover", "origin_cover", "originCover") ?? aw.obj("image_post_info")?.arr("images").first?.url("display_image")
    }
}
