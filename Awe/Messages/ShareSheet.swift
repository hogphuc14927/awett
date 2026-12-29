// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

/// Chia sẻ video TikTok: sao chép liên kết, gửi qua Tin nhắn TikTok hoặc menu chia sẻ iOS.
struct ShareSheet: View {
    let post: Post
    @Environment(AweClient.self) private var client
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Button {
                    UIPasteboard.general.url = post.webURL
                    dismiss()
                    router.say("Đã sao chép liên kết")
                } label: {
                    pill("Sao chép liên kết", "link")
                }
                ShareLink(item: post.webURL) {
                    pill("Chia sẻ", "square.and.arrow.up")
                }
            }
            .buttonStyle(.plain)

            Button {
                UIPasteboard.general.url = post.webURL
                dismiss()
                if client.session == .signedIn {
                    router.say("Đã sao chép liên kết để dán vào tin nhắn")
                    router.open(.messages)
                } else {
                    router.showsLogin = true
                }
            } label: {
                pill("Gửi qua Tin nhắn TikTok", "bubble.left.and.bubble.right")
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.top, 28)
        .padding(.bottom, 20)
        .ignoresSafeArea(.container, edges: .horizontal)
        .presentationDetents([.height(200)])
        .presentationDragIndicator(.visible)
        .quietSheet(dim: 0.55)
        .environment(\.colorScheme, .dark)
        .hostsLogin()
    }

    private func pill(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.subheadline.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(.primary.opacity(0.1), in: .capsule)
            .contentShape(.capsule)
    }
}
