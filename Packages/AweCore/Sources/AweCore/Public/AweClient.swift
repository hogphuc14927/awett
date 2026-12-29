// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import Foundation
import Observation
import WebKit

/// Lớp giao tiếp chính của ứng dụng: toàn bộ request, phiên đăng nhập và tải media của TikTok quốc tế đi qua đây.
@MainActor
@Observable
public final class AweClient {
    public static let shared = AweClient()

    public enum Session: Equatable { case unknown, guest, signedIn }
    public private(set) var session: Session = .unknown
    /// Hồ sơ tài khoản của mình, đọc một lần sau khi đăng nhập
    public private(set) var me: Profile?
    /// Tăng +1 mỗi khi đăng nhập / đăng xuất / đổi tài khoản để các danh sách tải lại
    public private(set) var generation = 0

    /// Giữ lazy để các file nội bộ cũ biên dịch trơn tru mà không khởi tạo WebKit Douyin
    @ObservationIgnored lazy var bridge = DouyinBridge()
    @ObservationIgnored private var lastReported: String?

    private init() {
        NotificationCenter.default.addObserver(forName: .aweSessionChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.sessionChanged() }
        }
        Task {
            await TTSession.shared.start()
            await refreshSession()
        }
    }

    // MARK: Tài khoản

    private func refreshSession() async {
        session = await TTSession.shared.loggedIn() ? .signedIn : .guest
        if session == .signedIn {
            if me == nil, let d = UserDefaults.standard.data(forKey: Self.meKey), let u = try? JSONDecoder().decode(DYUser.self, from: d) { show(u) }
            await loadMe()
        } else { me = nil }
    }

    private func sessionChanged() async {
        TTBridge.shared.reload()
        Resume.clear()
        Inbox.shared.reset()
        me = nil
        UserDefaults.standard.removeObject(forKey: Self.meKey)
        session = await TTSession.shared.loggedIn() ? .signedIn : .guest
        generation += 1
        if session == .signedIn { await loadMe() }
    }

    @ObservationIgnored private var loginChecked = (at: Date.distantPast, ok: true)
    public func stillSignedIn() async -> Bool {
        if Date.now.timeIntervalSince(loginChecked.at) < 20 { return loginChecked.ok }
        let ok = (try? await TTBridge.shared.selfProfile()) != nil
        loginChecked = (.now, ok)
        return ok
    }

    private static let meKey = "tt.me.profile"
    private func show(_ u: DYUser) {
        me = Profile(u)
        TTBridge.shared.selfSecCache = u.secUid
    }

    public func loadMe() async {
        guard let u = try? await TTBridge.shared.selfProfile() else { return }
        show(u)
        UserDefaults.standard.set(try? JSONEncoder().encode(u), forKey: Self.meKey)
    }

    /// Khởi động sẵn trang ký request ẩn của TikTok
    public func warmUp() { _ = TTWeb.shared.web }

    public nonisolated static func log(_ s: @autoclosure () -> String) { DYLiveModel.log(s()) }

    /// AVURLAsset có sẵn header + cookie cho CDN TikTok
    public static func mediaAsset(_ url: URL) -> AVURLAsset { DYMedia.asset(url) }

    public static func logLaunch(_ step: String) {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return }
        let t = info.kp_proc.p_starttime, start = Double(t.tv_sec) + Double(t.tv_usec) / 1e6
        DYLiveModel.log("TTLAUNCH \(step) \(Int((Date.now.timeIntervalSince1970 - start) * 1000))ms")
    }

    /// Xuất phiên đăng nhập TikTok ra tệp JSON
    public func exportLogin() async throws -> URL { try await TTSession.shared.export() }

    /// Nhập phiên đăng nhập TikTok từ tệp đã xuất
    public func importLogin(_ data: Data) async throws {
        try await TTSession.shared.use(data)
        await sessionChanged()
        guard me == nil else { return }
        do { me = Profile(try await TTBridge.shared.selfProfile()) } catch {
            guard case .needsLogin = AweError.from(error) else { return }
            try await signOut(localOnly: true)
            throw AweError.failed("Phiên đăng nhập đã hết hạn")
        }
    }

    /// Đăng xuất khỏi TikTok trên thiết bị này
    public func signOut(localOnly: Bool = false) async throws {
        await TTSession.shared.clear()
        await sessionChanged()
    }

    // MARK: Luồng video

    /// Đề xuất (For You)
    public func recommended() async throws -> [Post] {
        try await wrap {
            for _ in 0..<2 {
                let items = try await TTBridge.shared.fetchFeed()
                if !items.isEmpty { return items.map(Post.init) }
            }
            return []
        }
    }

    /// Đang follow
    public func following(_ cursor: String?) async throws -> Page<Post> {
        try await wrap {
            try requireLogin()
            return Self.page(try await TTBridge.shared.followFeed(cursor: cursor ?? "0"))
        }
    }

    public func post(_ id: String) async throws -> Post {
        try await wrap { Post(try await TTBridge.shared.itemDetail(id)) }
    }

    public func reportWatching(_ post: Post, previousSeen: Bool) {
        guard post.live == nil, lastReported != post.id else { return }
        lastReported = post.id
    }

    // MARK: Tương tác

    public func setLiked(_ post: Post, _ on: Bool) async throws {
        try requireLogin()
        try await wrap { try await TTBridge.shared.digg(post.id, like: on) }
    }

    public func setCollected(_ post: Post, _ on: Bool) async throws {
        try requireLogin()
        try await wrap { try await TTBridge.shared.collect(post.id, add: on) }
    }

    public func notInterested(_ post: Post) async throws {
        try requireLogin()
        try await wrap { try await TTBridge.shared.dislike(post.id) }
    }

    public func setFollowed(_ author: Author, _ on: Bool) async throws {
        try requireLogin()
        try await wrap {
            try await TTBridge.shared.follow(secUid: author.secUid, uid: author.uid, on: on)
            TTBridge.shared.rememberFollow(author.raw, followed: on)
        }
    }

    // MARK: Bình luận

    public func comments(_ post: Post, _ cursor: String?) async throws -> (page: Page<Comment>, total: Int) {
        try await wrap {
            let r = try await TTBridge.shared.comments(post.id, cursor: Int(cursor ?? "0") ?? 0)
            return (Page(r.items.map(Comment.init), String(r.cursor), r.hasMore), r.total)
        }
    }

    public func replies(_ post: Post, to comment: Comment, _ cursor: String?) async throws -> Page<Comment> {
        try await wrap {
            let r = try await TTBridge.shared.replies(post.id, commentID: comment.id, cursor: Int(cursor ?? "0") ?? 0)
            return Page(r.items.map(Comment.init), String(r.cursor), r.hasMore)
        }
    }

    public func send(_ text: String, image: Data? = nil, on post: Post, thread: Comment? = nil, target: Comment? = nil) async throws -> Comment {
        try requireLogin()
        return try await wrap {
            Comment(try await TTBridge.shared.publishComment(post.id, text: text, replyID: thread?.id, replyToReplyID: target?.id))
        }
    }

    public func setLiked(_ comment: Comment, on post: Post, _ liked: Bool) async throws {
        try requireLogin()
        try await wrap { try await TTBridge.shared.diggComment(comment.id, awemeID: post.id, like: liked) }
    }

    public func friends() async -> [Author] {
        guard session == .signedIn else { return [] }
        return await TTBridge.shared.followingUsers().map(Author.init)
    }

    public func delete(_ comment: Comment) async throws {
        try requireLogin()
        try await wrap { try await TTBridge.shared.deleteComment(comment.id) }
    }

    public func isMine(_ comment: Comment) -> Bool { me != nil && comment.author.secUid != nil && comment.author.secUid == me?.author.secUid }
    public func isMe(_ author: Author) -> Bool { me != nil && author.secUid != nil && author.secUid == me?.author.secUid }

    func sendDanmaku(_ text: String, on post: Post, at time: Double) async throws -> String {
        throw AweError.failed("TikTok không hỗ trợ đạn mạc video")
    }

    public func composeBegan() {
        warmUp()
    }

    // MARK: Hồ sơ & Danh sách

    public func profile(_ author: Author) async throws -> Profile {
        guard let sec = author.secUid else { throw AweError.failed("Không tải được thông tin tác giả") }
        return try await wrap { Profile(try await TTBridge.shared.userProfile(secUid: sec)) }
    }

    public func isFollowing(_ author: Author) async -> Bool {
        await TTBridge.shared.isFollowing(author.raw)
    }

    public func posts(of author: Author, _ cursor: String?) async throws -> Page<Post> {
        guard let sec = author.secUid else { throw AweError.failed("Không tải được thông tin tác giả") }
        return try await wrap { Self.page(try await TTBridge.shared.userPosts(sec, cursor: cursor ?? "0")) }
    }

    public func library(_ kind: Library, _ cursor: String?) async throws -> Page<Post> {
        try requireLogin()
        return try await wrap { Self.page(try await TTBridge.shared.myList(kind, cursor: cursor ?? "0")) }
    }

    // MARK: Tìm kiếm & Khám phá

    public func hotTopics(_ board: HotBoard = .hot) async -> [HotTopic] {
        let g = await TTBridge.shared.guesses()
        return g.enumerated().map { i, item in
            HotTopic(title: item.word, rank: i + 1, heat: 0, label: nil, sentence: item.word)
        }
    }

    public func posts(on topic: HotTopic, _ cursor: String?) async throws -> Page<Post> {
        try await searchPosts(topic.title, cursor)
    }

    /// Khám phá (thay cho Đồng thành của Douyin)
    public func explore() async throws -> [Post] {
        try await wrap { try await TTBridge.shared.exploreFeed().map(Post.init) }
    }

    public func nearby(_ city: City) async throws -> [Post] {
        try await explore()
    }

    public func notes(_ cursor: String?) async throws -> Page<Post> {
        try await wrap { Page(try await TTBridge.shared.exploreFeed().map(Post.init), "more", true) }
    }

    public func guesses() async -> [Guess] { await TTBridge.shared.guesses() }

    public func suggestions(_ text: String) async -> [String] { await TTBridge.shared.suggest(text) }

    public func searchPosts(_ text: String, _ cursor: String?) async throws -> Page<Post> {
        try await wrap { Self.page(try await TTBridge.shared.searchPosts(text, offset: cursor ?? "0")) }
    }

    public func searchUsers(_ text: String, _ cursor: String?) async throws -> Page<Author> {
        try await wrap {
            let r = try await TTBridge.shared.searchUsers(text, offset: cursor ?? "0")
            return Page(r.items.map(Author.init), r.cursor, r.hasMore)
        }
    }

    // MARK: LIVE

    public func liveRooms(reset: Bool) async throws -> [LiveRoom] {
        try await wrap {
            try await TTBridge.shared.liveRooms().filter { !$0.isAudioOnly }.map(LiveRoom.init)
        }
    }

    public func livePosts(reset: Bool) async throws -> [Post] {
        try await wrap {
            try await TTBridge.shared.liveRooms().filter { !$0.isAudioOnly && !$0.liveStreams.isEmpty }.map { r in
                Post(DYAweme(id: "live_\(r.id)", desc: r.title, width: r.portrait ? 1080 : 1920, height: r.portrait ? 1920 : 1080, duration: 0, play: nil, cover: r.cover, images: [],
                             author: .init(name: r.owner, avatar: r.avatar, secUid: r.ownerSec, uid: r.ownerUID, follow: r.ownerFollow),
                             stats: .init(digg: 0, comment: 0, collect: 0, share: 0), music: "", isCollect: nil, awemeType: 101,
                             live: .init(roomID: r.id, webRid: r.webRid, title: r.title, owner: r.owner, avatar: r.avatar, cover: r.cover, viewers: r.viewers,
                                         hls: r.hls, flv: r.flv ?? [:], portrait: r.portrait, def: r.def, ownerSec: r.ownerSec, ownerUID: r.ownerUID, ownerFollow: r.ownerFollow)))
            }
        }
    }

    public func followedLiveRooms() async -> [LiveRoom] {
        guard session == .signedIn else { return [] }
        return await TTBridge.shared.followedLiveRooms().map(LiveRoom.init)
    }

    public func resolve(_ room: LiveRoom) async throws -> LiveRoom {
        guard room.streams.isEmpty else { return room }
        return try await wrap { LiveRoom(try await TTBridge.shared.resolveLiveRoom(uniqueId: room.webRid)) }
    }

    // MARK: Thông báo

    public func notices(_ group: Notice.Group, _ cursor: String?) async throws -> Page<Notice> {
        try requireLogin()
        return try await wrap {
            let r = try await TTBridge.shared.notices(group: group, maxTime: Int(cursor ?? "0") ?? 0)
            return Page(r.items.map(Notice.init), String(r.maxTime), r.hasMore)
        }
    }

    public func unreadNotices() async -> Int? {
        guard session == .signedIn else { return 0 }
        return await TTBridge.shared.unreadNoticeCount()
    }

    // MARK: Tải xuống

    public func download(_ post: Post) async throws -> (files: [URL], isVideo: Bool) {
        let sources = post.isGallery ? post.images : [post.raw.play.flatMap(URL.init(string:))].compactMap { $0 }
        guard !sources.isEmpty else { throw AweError.failed("Không thể lưu nội dung này") }
        if !post.isGallery, let local = DYVideoCache.localURL(post.id) { return ([local], true) }
        var files: [URL] = []
        for (i, url) in sources.enumerated() {
            var r = URLRequest(url: url)
            DYMedia.headers.forEach { r.setValue($1, forHTTPHeaderField: $0) }
            let (tmp, resp) = try await URLSession.shared.download(for: r)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw AweError.failed("Tải xuống thất bại, vui lòng thử lại") }
            let to = FileManager.default.temporaryDirectory.appendingPathComponent("\(post.id)_\(i)." + (post.isGallery ? "img" : "mp4"))
            try? FileManager.default.removeItem(at: to)
            try FileManager.default.moveItem(at: tmp, to: to)
            files.append(to)
        }
        return (files, !post.isGallery)
    }

    // MARK: Bộ nhớ đệm

    public nonisolated static func cacheBytes() -> Int { DYVideoCache.usedBytes() + DYStreamStore.shared.usedBytes() }
    public nonisolated static func clearCache() {
        DYVideoCache.clear()
        DYStreamStore.shared.clearAll()
    }

    // MARK: Nội bộ

    private static func page(_ r: (items: [DYAweme], cursor: String, hasMore: Bool)) -> Page<Post> {
        Page(r.items.map(Post.init), r.cursor, r.hasMore)
    }

    private func requireLogin() throws { if session != .signedIn { throw AweError.needsLogin } }

    func verified(_ error: Error) async -> Error { error }

    private func wrap<T>(_ body: () async throws -> T) async throws -> T {
        do { return try await body() }
        catch is CancellationError { throw CancellationError() }
        catch { throw AweError.from(error) }
    }
}
