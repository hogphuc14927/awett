// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI
import WebKit

/// Màn hình Tin nhắn TikTok: nhúng trực tiếp giao diện nhắn tin chính thức của TikTok Web
/// (hỗ trợ đầy đủ chat 1-1, gửi ảnh/sticker/video, reaction, tin nhắn chờ, đọc thời gian thực),
/// kèm nút mở Thông báo tương tác (thích, bình luận, nhắc đến, follower).
struct MessagesScreen: View {
    @Environment(AweClient.self) private var client
    @Environment(Router.self) private var router
    @State private var webView: WKWebView?

    var body: some View {
        Group {
            if client.session == .guest {
                ContentUnavailableView {
                    Label("Chưa đăng nhập", systemImage: "bubble.left.and.bubble.right")
                } description: {
                    Text("Đăng nhập TikTok để nhắn tin và xem thông báo tương tác.")
                } actions: {
                    Button("Đăng nhập") { router.showsLogin = true }.buttonStyle(.glass)
                }
            } else {
                ZStack {
                    if let webView {
                        WebHost(view: webView)
                            .ignoresSafeArea(edges: .bottom)
                    } else {
                        ProgressView()
                    }
                }
            }
        }
        .navigationTitle("Tin nhắn")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Thông báo", systemImage: "bell") { router.open(.notices) }
                    .badge(router.unread)
                if client.session == .signedIn {
                    Button("Tải lại", systemImage: "arrow.clockwise") {
                        webView?.reload()
                    }
                }
            }
        }
        .task(id: "\(client.generation)|\(client.session)") {
            await router.countNotices()
            if client.session == .signedIn {
                if webView == nil {
                    webView = TikTokWeb.makeWebView(url: TikTokWeb.messagesURL, desktop: true)
                } else {
                    webView?.load(URLRequest(url: TikTokWeb.messagesURL))
                }
            } else {
                webView = nil
            }
        }
    }
}

/// Giữ lại cho tương thích route
struct StrangersScreen: View {
    var body: some View {
        MessagesScreen()
    }
}

struct StreakBadge: View {
    let streak: Streak
    var body: some View { EmptyView() }
}
