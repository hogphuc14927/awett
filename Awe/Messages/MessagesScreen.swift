// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI
import WebKit

/// Màn hình Tin nhắn theo đúng giao diện native tối giản của Awe:
/// dòng đầu là "Thông báo tương tác" (có chấm đỏ số lượng),
/// bên dưới là mục mở Hộp thư TikTok trực tiếp để nhắn tin đầy đủ 100% không bị Argus TLB chặn.
struct MessagesScreen: View {
    @Environment(AweClient.self) private var client
    @Environment(Router.self) private var router
    @State private var opensInbox = false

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
                List {
                    entry("Thông báo tương tác", "heart", router.unread) { router.open(.notices) }
                    entry("Hộp thư TikTok", "bubble.left.and.bubble.right", 0) { opensInbox = true }
                    ContentUnavailableView {
                        Label("Chưa tải tin nhắn trực tiếp", systemImage: "bubble")
                    } description: {
                        Text("Chạm \"Hộp thư TikTok\" ở trên để nhắn tin, gửi ảnh, sticker và reaction.")
                    } actions: {
                        Button("Mở Hộp thư") { opensInbox = true }.buttonStyle(.glass)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 52)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .refreshable { await router.countNotices() }
            }
        }
        .navigationTitle("Tin nhắn")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(client.generation)|\(client.session)") {
            await router.countNotices()
        }
        .navigationDestination(isPresented: $opensInbox) {
            TikTokInboxScreen()
        }
    }

    private func entry(_ title: String, _ symbol: String, _ count: Int, _ open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: .medium))
                    .frame(width: 52, height: 52)
                    .background(.primary.opacity(0.08), in: .circle)
                Text(title).font(.body)
                Spacer(minLength: 0)
                UnreadDot(count: count)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowSeparator(.hidden)
        .listRowInsets(.init(top: 11, leading: 20, bottom: 11, trailing: 20))
        .listRowBackground(Color.clear)
    }
}

private struct UnreadDot: View {
    let count: Int
    var body: some View {
        if count > 0 {
            Text(count > 99 ? "99+" : "\(count)")
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .frame(minWidth: 18, minHeight: 18)
                .background(Color.brand, in: .capsule)
        }
    }
}

/// Giao diện Hộp thư TikTok Web đầy đủ (chat 1-1, ảnh, sticker, video, reaction, tin nhắn chờ)
private struct TikTokInboxScreen: View {
    @State private var webView: WKWebView?

    var body: some View {
        ZStack {
            if let webView {
                WebHost(view: webView)
                    .ignoresSafeArea(edges: .bottom)
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Hộp thư TikTok")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Tải lại", systemImage: "arrow.clockwise") { webView?.reload() }
            }
        }
        .onAppear {
            if webView == nil {
                webView = TikTokWeb.makeWebView(url: TikTokWeb.messagesURL, desktop: true)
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
