// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

/// 首页：几面卡片墙并排，点标题或者左右划切换。看视频时往回划，就缩回墙上它自己的那张
struct WallScreen: View {
    let zoom: Namespace.ID
    @Environment(AweClient.self) private var client
    @Environment(Router.self) private var router
    @State private var strip: CGFloat = 0
    @State private var at: Stream? = StreamOrder.shared.first

    var body: some View {
        ScrollView(.horizontal) {
            // 两面墙之间空出系统侧栏那么宽，不然隔壁那面会从侧栏底下露出来
            LazyHStack(spacing: strip) {
                ForEach(StreamOrder.shared.shown, id: \.self) { s in
                    page(s).containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
        .scrollPosition(id: $at)
        .onChange(of: at) { _, s in if let s, router.path.isEmpty { router.stream = s } }
        .onChange(of: router.stream) { _, s in if router.path.isEmpty, at != s { withAnimation(.smooth(duration: 0.3)) { at = s } } }
        // 看视频时换了频道，这边盖在底下不跟着动，露出来再对上
        .onChange(of: router.path.isEmpty) { _, shown in if shown { at = router.stream } }
        .onGeometryChange(for: CGFloat.self) { max($0.safeAreaInsets.leading, $0.safeAreaInsets.trailing) } action: { strip = $0 }
        .scrollIndicators(.hidden)
        // 墙一直在栈底，真正露出来才算
        .onChange(of: router.path.isEmpty) { _, shown in if shown { client.warmUp() } }
        .onChange(of: Locator.shared.city) { old, _ in
            guard old != nil else { return }
            router.nearby.reset()
            Task { await router.nearby.reload() }
        }
        .safeAreaBar(edge: .bottom) { if let s = router.left, let post = router.model(s).current { ResumePill(post: post, zoom: zoom).padding(.bottom, 6) } }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { StreamTabs() }.sharedBackgroundVisibility(.hidden)
            // 不是系统按钮，留在顶上那一行，不进侧栏
            ToolbarItem(placement: .topBarTrailing) {
                Image(systemName: "magnifyingglass").font(.title3.weight(.semibold)).frame(width: 44, height: 44).contentShape(.rect)
                    .onTapGesture { router.open(.search) }
                    .accessibilityAddTraits(.isButton).accessibilityLabel("Tìm kiếm")
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Tin nhắn", systemImage: "bubble") { router.open(.messages) }.badge(router.allUnread)
                Button("Hồ sơ", systemImage: "person") { router.open(.me) }
            }
        }
    }

    @ViewBuilder private func page(_ s: Stream) -> some View {
        switch s {
        case .recommended: Wall(model: router.recommended, zoom: zoom)
        case .following: FollowingWebPage()
        case .nearby: Wall(model: router.nearby, zoom: zoom)
        case .live: LiveGrid(isFront: router.stream == .live && router.path.isEmpty)
        }
    }
}

/// Đang follow: dùng TikTok Web đã dọn giao diện tối để xem đúng danh sách người bạn đang theo dõi.
struct FollowingWebPage: View {
    var topInset: CGFloat = 0
    @Environment(AweClient.self) private var client
    @Environment(Router.self) private var router
    @State private var reloadToken = 0

    var body: some View {
        if client.session == .guest {
            ContentUnavailableView {
                Label("Đăng nhập để xem mục Đang follow", systemImage: "person.2")
            } actions: {
                Button("Đăng nhập") { router.showsLogin = true }.buttonStyle(.glass)
            }
        } else {
            ZStack(alignment: .bottomTrailing) {
                TikTokWebPanel(url: TikTokWeb.followingURL, desktop: true, hideSidebar: true, reloadToken: reloadToken)
                    .padding(.top, topInset)
                    .ignoresSafeArea(edges: .bottom)
                Button { reloadToken += 1 } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular, in: .circle)
                .padding(.trailing, 16)
                .padding(.bottom, 20)
                .accessibilityLabel("Tải lại Đang follow")
            }
        }
    }
}

/// 刚才看的那条，点了回去接着看
private struct ResumePill: View {
    let post: Post
    let zoom: Namespace.ID
    @Environment(Router.self) private var router
    var body: some View {
        Button(action: router.resume) {
            HStack(spacing: 10) {
                RemoteImage(url: post.poster, pixels: 120).frame(width: 34, height: 34).clipShape(.rect(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Quay lại video vừa xem").font(.footnote.weight(.semibold))
                    Text(post.author.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Image(systemName: post.live != nil ? "dot.radiowaves.left.and.right" : post.isGallery ? "photo" : "play.fill").font(.system(size: 13, weight: .semibold))
                    .frame(width: 26)
            }
            .padding(.leading, 7).padding(.trailing, 10).frame(height: 48).frame(maxWidth: 240)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(.page.opacity(0.5)), in: .capsule)
        .matchedTransitionSource(id: "pill", in: zoom) { $0.clipShape(.rect(cornerRadius: 24)) }
        .fixedSize()
    }
}

private struct Wall: View {
    let model: FeedModel
    let zoom: Namespace.ID
    @Environment(Router.self) private var router
    @State private var position = ScrollPosition()
    @State private var shelf = Shelf()
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            CardWall(posts: model.posts, shelf: shelf, zoom: zoom) { i in
                model.start(at: i)
                if let s = Stream.allCases.first(where: { router.model($0) === model }) { router.stream = s }
                router.open(.feed)
            } loadMore: { await model.loadMore() }
        }
        .scrollPosition($position)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .refreshable { await model.reload() }
        .overlay { FeedPlaceholder(model: model) }
        .task { await model.loadIfNeeded() }
        // 看到哪条，墙就先滚到哪条，缩回来时才落得准
        .onChange(of: model.index) {
            shelf.arrange(model.posts)
            if shelf.places.indices.contains(model.index) { position.scrollTo(y: max(shelf.places[model.index].frame.midY - height / 2, 0)) }
        }
    }
}

struct FeedPlaceholder: View {
    let model: FeedModel
    @Environment(Router.self) private var router

    var body: some View {
        switch model.phase {
        case .ready: EmptyView()
        case .loading: ProgressView().controlSize(.large)
        case .empty: ContentUnavailableView("Chưa có nội dung", systemImage: "play.rectangle")
        case .needsLogin:
            ContentUnavailableView { Label("Đăng nhập để xem mục Đang follow", systemImage: "person.2") } actions: {
                Button("Đăng nhập") { router.showsLogin = true }.buttonStyle(.glass)
            }
        case .failed(let why):
            ContentUnavailableView { Label("Không thể tải", systemImage: "wifi.exclamationmark") } description: { Text(why) } actions: {
                Button("Thử lại") { Task { await model.reload() } }.buttonStyle(.glass)
            }
        }
    }
}
