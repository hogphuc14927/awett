// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

/// LIVE: hiển thị trực tiếp TikTok LIVE (dùng chung phiên đăng nhập) để xem và chat đầy đủ không bị lỗi 403.
struct LiveGrid: View {
    var isFront = true
    var topInset: CGFloat = 0
    @State private var reloadToken = 0

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            TikTokWebPanel(url: TikTokWeb.liveURL, desktop: true, hideSidebar: true, reloadToken: reloadToken)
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
            .accessibilityLabel("Tải lại LIVE")
        }
    }
}
